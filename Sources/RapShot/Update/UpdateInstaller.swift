import AppKit
import CryptoKit
import Security

/// What `dist/latest.json` in the GitHub repo describes.
struct UpdateManifest: Decodable {
    let version: String
    let build: String?
    let url: URL
    let sha256: String?
    let notes: String?
    let minimumSystemVersion: String?
}

enum UpdateError: LocalizedError {
    case badResponse(Int)
    case checksumMismatch
    case mountFailed(String)
    case appMissingInImage
    case signatureMismatch(OSStatus)
    case wrongBundle(String)
    case notInstallable(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): "The update server answered with HTTP \(code)."
        case .checksumMismatch: "The downloaded file is damaged (checksum mismatch)."
        case .mountFailed(let why): "Couldn't open the downloaded disk image. \(why)"
        case .appMissingInImage: "The disk image doesn't contain RapShot.app."
        case .signatureMismatch(let status):
            "The downloaded app isn't signed by the same developer as this one (code \(status)), so it wasn't installed."
        case .wrongBundle(let id): "The downloaded app has an unexpected identifier (\(id))."
        case .notInstallable(let why): why
        }
    }
}

/// Version strings like "1.0", "1.2.3".
func isVersion(_ a: String, newerThan b: String) -> Bool {
    let pa = a.split(separator: ".").map { Int($0) ?? 0 }
    let pb = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
        if x != y { return x > y }
    }
    return false
}

/// Network + disk work for an update. No UI here.
enum UpdateInstaller {
    static func fetchManifest(from url: URL) async throws -> UpdateManifest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        request.setValue("RapShot", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw UpdateError.badResponse(http.statusCode)
        }
        return try JSONDecoder().decode(UpdateManifest.self, from: data)
    }

    /// Downloads the DMG, checks it, and copies the new RapShot.app into a private
    /// staging folder. Returns the staged app.
    static func downloadAndStage(_ manifest: UpdateManifest) async throws -> URL {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("RapShot-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        // 1. Download
        let dmg = work.appendingPathComponent("RapShot.dmg")
        if manifest.url.isFileURL {
            try FileManager.default.copyItem(at: manifest.url, to: dmg)
        } else {
            var request = URLRequest(url: manifest.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
            request.setValue("RapShot", forHTTPHeaderField: "User-Agent")
            let (tmp, response) = try await URLSession.shared.download(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw UpdateError.badResponse(http.statusCode)
            }
            try FileManager.default.moveItem(at: tmp, to: dmg)
        }

        // 2. Checksum
        if let expected = manifest.sha256?.lowercased(), !expected.isEmpty {
            let digest = SHA256.hash(data: try Data(contentsOf: dmg, options: .mappedIfSafe))
            let actual = digest.map { String(format: "%02x", $0) }.joined()
            guard actual == expected else { throw UpdateError.checksumMismatch }
        }

        // 3. Mount (hidden), copy the app out, unmount
        let mountPoint = work.appendingPathComponent("mnt", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let attach = try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-noautoopen", "-noverify",
                                                  "-readonly", "-mountpoint", mountPoint.path])
        guard attach.status == 0 else { throw UpdateError.mountFailed(attach.output) }
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"]) }

        let appInImage = mountPoint.appendingPathComponent("RapShot.app")
        guard FileManager.default.fileExists(atPath: appInImage.path) else { throw UpdateError.appMissingInImage }

        let staged = work.appendingPathComponent("RapShot.app")
        let ditto = try run("/usr/bin/ditto", [appInImage.path, staged.path])
        guard ditto.status == 0 else { throw UpdateError.mountFailed(ditto.output) }

        // 4. Must be our app, signed by the same developer as the running copy
        try verify(staged)
        return staged
    }

    static func verify(_ app: URL) throws {
        let bundleID = Bundle(url: app)?.bundleIdentifier ?? "?"
        guard bundleID == Bundle.main.bundleIdentifier else { throw UpdateError.wrongBundle(bundleID) }

        var me: SecCode?
        var meStatic: SecStaticCode?
        var requirement: SecRequirement?
        var candidate: SecStaticCode?
        var status = SecCodeCopySelf([], &me)
        if status == errSecSuccess, let me { status = SecCodeCopyStaticCode(me, [], &meStatic) }
        if status == errSecSuccess, let meStatic { status = SecCodeCopyDesignatedRequirement(meStatic, [], &requirement) }
        if status == errSecSuccess { status = SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) }
        if status == errSecSuccess, let candidate {
            status = SecStaticCodeCheckValidity(candidate, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures),
                                                requirement)
        }
        guard status == errSecSuccess else { throw UpdateError.signatureMismatch(status) }
    }

    /// Where the running app lives, if it can be replaced in place.
    static func installLocation() throws -> URL {
        let current = Bundle.main.bundleURL
        let path = current.path
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            throw UpdateError.notInstallable("RapShot is running from the disk image. Move it to Applications first.")
        }
        let parent = current.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parent),
              FileManager.default.isWritableFile(atPath: path) else {
            throw UpdateError.notInstallable("You don't have permission to replace \(path).")
        }
        return current
    }

    /// Swaps the app on disk once this process has quit, then relaunches it.
    /// Rolls back to the old copy if the copy fails.
    static func replaceAndRelaunch(staged: URL, target: URL) throws {
        let script = """
        pid="$1"; src="$2"; dst="$3"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        rm -rf "$dst.old"
        if mv "$dst" "$dst.old" && /usr/bin/ditto "$src" "$dst"; then
          rm -rf "$dst.old"
        else
          rm -rf "$dst"; mv "$dst.old" "$dst"
        fi
        rm -rf "$(dirname "$src")"
        /usr/bin/open "$dst"
        """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script, "rapshot-update", String(ProcessInfo.processInfo.processIdentifier),
                          staged.path, target.path]
        try task.run()
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> (status: Int32, output: String) {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = args
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
