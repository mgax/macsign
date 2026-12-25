// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MacSign",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SigningCore"),
        .executableTarget(name: "MacSign", dependencies: ["SigningCore"]),
        .testTarget(
            name: "SigningCoreTests",
            dependencies: ["SigningCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
