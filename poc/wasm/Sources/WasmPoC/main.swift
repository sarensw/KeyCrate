// Proof of concept for #15: KeyCrate plugins as WebAssembly modules, run by WasmKit (an interpreter, no JIT).
//
// One host interface for every plugin, whatever language built it. Imports, module "keycrate":
//   set_title(ptr, len)          the key's title, UTF-8 in the plugin's memory. Always granted.
//   http_get(ptr, len) -> id     the "network" capability. The answer comes later through on_http.
// Exports: memory, alloc(len) -> ptr, on_press(), and on_http(id, status, ptr, len) when it asks for the network.
//
// Usage: swift run -c release WasmPoC <plugin.wasm>

// ponytail: Store.resourceLimiter is SPI in WasmKit 0.5.0, and the only hook that caps memory.growth.
@_spi(Fuzzing) import WasmKit
import Foundation

struct PluginError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// Caps a plugin's linear memory: memory.grow past it fails inside the plugin, like an out-of-memory.
final class MemoryCap: ResourceLimiter, @unchecked Sendable {
    let bytes: Int
    init(bytes: Int) { self.bytes = bytes }
    func limitMemoryGrowth(to desired: Int) throws -> Bool { desired <= bytes }
}

final class Plugin {
    let store: Store
    let ticker: EpochTicker
    var instance: Instance!
    private(set) var title = ""
    private var requests: Int32 = 0

    /// Capabilities are imports: one the user didn't grant isn't linked, so a plugin that needs it doesn't load.
    init(wasm: [UInt8], granted: Set<String>, memoryLimit: Int) throws {
        let engine = Engine(configuration: EngineConfiguration(epochInterruption: true))
        ticker = engine.epochTicker
        store = Store(engine: engine)
        store.resourceLimiter = MemoryCap(bytes: memoryLimit)
        var imports = Imports()
        imports.define(module: "keycrate", name: "set_title", Function(store: store, parameters: [.i32, .i32]) { [unowned self] caller, args in
            title = try Self.string(caller, args[0], args[1])
            return []
        })
        if granted.contains("network") {
            imports.define(module: "keycrate", name: "http_get", Function(store: store, parameters: [.i32, .i32], results: [.i32]) { [unowned self] caller, args in
                requests += 1
                get(try Self.string(caller, args[0], args[1]), id: requests)
                return [.i32(UInt32(bitPattern: requests))]
            })
        }
        instance = try parseWasm(bytes: wasm).instantiate(store: store, imports: imports)
    }

    /// Runs an export, and stops it after `limit` seconds: a watchdog advances the engine's epoch past the deadline.
    @discardableResult
    func call(_ name: String, _ args: [Value] = [], limit: TimeInterval = 0.1) throws -> [Value] {
        guard let function = instance.exports[function: name] else { throw PluginError("the plugin has no \(name)") }
        store.setEpochDeadline(ticksBeyondCurrent: 1)
        let watchdog = DispatchWorkItem { [ticker] in ticker.increment() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: watchdog)
        defer { watchdog.cancel() }
        return try function(args)
    }

    /// Stops a running call now, from any thread.
    func cancel() { ticker.increment() }

    private static func string(_ caller: borrowing Caller, _ pointer: Value, _ count: Value) throws -> String {
        guard let memory = caller.instance?.exports[memory: "memory"] else { throw PluginError("the plugin has no memory") }
        return try memory.withUnsafeMutableBufferPointer(offset: UInt(pointer.i32), count: Int(count.i32)) { String(decoding: $0, as: UTF8.self) }
    }

    /// Asynchronous: the request runs on URLSession, and the answer goes into the plugin on the main thread,
    /// where all its calls run (a Store is thread-confined).
    private func get(_ address: String, id: Int32) {
        guard let url = URL(string: address), url.scheme == "https" else { return }
        URLSession.shared.dataTask(with: url) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { [weak self] in try? self?.answer(id, status: status, body: data ?? Data()) }
        }.resume()
    }

    private func answer(_ id: Int32, status: Int, body: Data) throws {
        guard let memory = instance.exports[memory: "memory"] else { return }
        let pointer = try call("alloc", [.i32(UInt32(body.count))])[0].i32
        try memory.withUnsafeMutableBufferPointer(offset: UInt(pointer), count: body.count) { body.copyBytes(to: $0) }
        try call("on_http", [.i32(UInt32(bitPattern: id)), .i32(UInt32(status)), .i32(pointer), .i32(UInt32(body.count))])
    }
}

/// This process's memory as Activity Monitor counts it (phys_footprint), and its peak.
func footprint() -> (now: Int, peak: Int) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? (Int(info.phys_footprint), Int(info.ledger_phys_footprint_peak)) : (-1, -1)
}

func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
func ms(_ seconds: TimeInterval) -> String { String(format: "%.3f ms", seconds * 1000) }

func timed<T>(_ body: () throws -> T) rethrows -> (T, TimeInterval) {
    let start = Date()
    let result = try body()
    return (result, Date().timeIntervalSince(start))
}

let path = CommandLine.arguments.dropFirst().first ?? "plugins/hello/target/wasm32-unknown-unknown/release/hello.wasm"
let wasm = try [UInt8](Data(contentsOf: URL(fileURLWithPath: path)))
let limit = 16 << 20
print("plugin: \(path), \(wasm.count) bytes")

let base = footprint().now
var (plugin, load): (Plugin?, TimeInterval) = try timed { try Plugin(wasm: wasm, granted: ["network"], memoryLimit: limit) }
let loaded = footprint().now
print("load (parse, translate lazily, instantiate): \(ms(load)), memory \(mb(loaded - base)) on top of \(mb(base))")

let (_, first) = try timed { try plugin!.call("on_press") }
let (_, thousand) = try timed { for _ in 0..<1000 { try plugin!.call("on_press") } }
print("press: first \(ms(first)), then \(ms(thousand / 1000)) each; title \"\(plugin!.title)\"")

let (spun, spinTime) = timed { Result { try plugin!.call("spin", limit: 0.1) } }
print("runaway loop, 100 ms limit: stopped after \(ms(spinTime)): \(spun)")
try plugin!.call("on_press")
print("after the stop, the plugin still works: \"\(plugin!.title)\"")

DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { [plugin] in plugin?.cancel() }
let (cancelled, cancelTime) = timed { Result { try plugin!.call("spin", limit: 10) } }
print("cancel from another thread after 50 ms: stopped after \(ms(cancelTime)): \(cancelled)")

let pages = try plugin!.call("hog", limit: 5)[0].i32
let afterHog = footprint().now
print("memory cap \(mb(limit)): the plugin got \(pages) more pages (\(mb(Int(pages) * 65536))) before memory.grow failed; process at \(mb(afterHog))")

do {
    _ = try Plugin(wasm: wasm, granted: [], memoryLimit: limit)
    print("without the network capability: loaded (unexpected)")
} catch {
    print("without the network capability: refused: \(error)")
}

try plugin!.call("fetch")
let fetchStart = Date()
let before = plugin!.title
while plugin!.title == before, Date().timeIntervalSince(fetchStart) < 10 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
print("async HTTP: \"\(plugin!.title)\" after \(ms(Date().timeIntervalSince(fetchStart))), the host kept running meanwhile")

let beforeMany = footprint().now
var many: [Plugin] = try (0..<20).map { _ in try Plugin(wasm: wasm, granted: ["network"], memoryLimit: limit) }
for one in many { try one.call("on_press") }
print("20 more plugins loaded and pressed once: \(mb((footprint().now - beforeMany) / 20)) each")

let loadedMany = footprint().now
many = []
print("cleanup: releasing the 20 took the process from \(mb(loadedMany)) to \(mb(footprint().now)) (\(mb(beforeMany)) before loading them)")
plugin = nil
print("end: \(mb(footprint().now)), peak \(mb(footprint().peak)); the first plugin's HTTP request brought URLSession in")
