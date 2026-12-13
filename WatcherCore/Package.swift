// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WatcherCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "WatcherCore", targets: ["WatcherCore"])],
    targets: [
        .target(
            name: "WatcherCore",
            resources: [
                // IEEE OUI registry (public data), copied from Priv8Scout. Vendor names for the device log.
                .copy("Resources/oui.tsv"),
                .copy("Resources/signatures.json"),
            ]
        ),
        .testTarget(
            name: "WatcherCoreTests",
            dependencies: ["WatcherCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
