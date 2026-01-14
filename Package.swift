// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "dandan",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "dandan",
            dependencies: [],
            path: "Sources/dandan",
            resources: [
                .copy("default-system-prompt.md"),
                .copy("locale-plurals.json")
            ]
        )
    ]
)
