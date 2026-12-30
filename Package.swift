// swift-tools-version: 5.10
// @repo-map: Defines the native app, monitoring library and offline tests.
import PackageDescription

let package = Package(
    name: "PowerWatch",
    platforms: [.macOS(.v14)],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68"
        ),
        .target(name: "PowerWatchCore"),
        .executableTarget(name: "PowerWatch", dependencies: ["PowerWatchCore", "Sparkle"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "PowerWatchTests", dependencies: ["PowerWatchCore"])
    ]
)
