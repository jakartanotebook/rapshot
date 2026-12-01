// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "RapShot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RapShot",
            path: "Sources/RapShot",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
