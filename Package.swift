// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyCrate",
    platforms: [.macOS("26.4")], // as in project.yml
    dependencies: [
        .package(url: "https://github.com/tailbeat/tailbeatkit", from: "2.0.0"),
        .package(url: "https://github.com/swiftwasm/WasmKit", exact: "0.5.1"), // as in project.yml
    ],
    targets: [
        .executableTarget(name: "KeyCrate", dependencies: [
            .product(name: "tb", package: "tailbeatkit"),
            .product(name: "WasmKit", package: "WasmKit"),
            .product(name: "WasmKitWASI", package: "WasmKit"),
        ]),
        .testTarget(name: "KeyCrateTests", dependencies: ["KeyCrate", .product(name: "WAT", package: "WasmKit")]),
    ],
    // ponytail: Swift 5 mode, Carbon/CoreAudio globals fight strict concurrency. Move to v6 when the prototype settles.
    swiftLanguageModes: [.v5]
)
