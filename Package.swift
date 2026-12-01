// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyCrate",
    platforms: [.macOS("26.4")], // as in project.yml
    dependencies: [
        .package(url: "https://github.com/tailbeat/tailbeatkit", from: "2.0.0"),
    ],
    targets: [
        .executableTarget(name: "KeyCrate", dependencies: [.product(name: "tb", package: "tailbeatkit")]),
        .testTarget(name: "KeyCrateTests", dependencies: ["KeyCrate"]),
    ],
    // ponytail: Swift 5 mode, Carbon/CoreAudio globals fight strict concurrency. Move to v6 when the prototype settles.
    swiftLanguageModes: [.v5]
)
