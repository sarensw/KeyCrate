// swift-tools-version: 6.0
import PackageDescription

// Proof of concept for #15: run KeyCrate plugins as WebAssembly modules with WasmKit.
let package = Package(
    name: "WasmPoC",
    platforms: [.macOS(.v15)], // WasmKit 0.5 needs macOS 15
    dependencies: [
        .package(url: "https://github.com/swiftwasm/WasmKit", from: "0.1.0"),
    ],
    targets: [
        .executableTarget(name: "WasmPoC", dependencies: [.product(name: "WasmKit", package: "WasmKit")]),
    ],
    swiftLanguageModes: [.v5] // as KeyCrate: plugin calls stay on the main thread
)
