// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "bbutterfly",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "bbutterfly",
            path: "Sources/bbutterfly",
            // Language mode v5: this is a single-threaded run-loop daemon whose
            // mutable state is touched only from the main thread (event-tap
            // callback and config-watcher both run there). Strict v6 concurrency
            // checking adds no safety here, only noise.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "bbutterflyTests",
            dependencies: ["bbutterfly"],
            path: "Tests/bbutterflyTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
