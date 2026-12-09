import Darwin
import Foundation
import tb
@_spi(Fuzzing) import WasmKit // Store.resourceLimiter is SPI in WasmKit 0.5.1, so the version is pinned exactly
import WasmKitWASI

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "extensions")

/// Runs extensions while the deck is open, and for a moment whenever KeyCrate readies it, so their keys are drawn
/// before it shows. Each is a WebAssembly module (WASI 0.1) that runs inside KeyCrate on a thread of its own and talks
/// JSON lines over stdin/stdout. Protocol: .claude/skills/keycrate-extension/SKILL.md.
final class ExtensionHost {
    var onMessage: (_ id: String, ExtensionMessage) -> Void = { _, _ in }
    var trace: ((String) -> Void)?   // every line in and out, for `keycrate check`
    private var running: [String: Runner] = [:]

    func send(_ ext: Extension, _ event: [String: Any]) {
        if running[ext.id] == nil {
            running[ext.id] = Runner(ext, deliver: { [weak self] runner, message in
                guard let self else { return }
                var message = message
                if let newer = running[ext.id], newer !== runner { // a run that started since speaks for the keys now
                    (message.title, message.symbol, message.level, message.icon) = (nil, nil, nil, nil)
                }
                onMessage(ext.id, message)
            }, trace: trace)
        }
        running[ext.id]?.send(event)
    }

    /// Once a second while the deck shows, so live keys need no timer of their own.
    func tick() {
        for runner in running.values { runner.send(["event": "tick"]) }
    }

    /// The deck closed. Each extension still finishes what a press started, then reads EOF (see Runner.finish).
    func stopAll() {
        for runner in running.values { runner.finish() }
        running = [:]
    }
}

/// One extension, from its first event until it has finished after the deck closed. It keeps itself alive meanwhile:
/// its thread, its stdout reader and its requests in flight hold on to it.
private final class Runner {
    private let ext: Extension
    private let deliver: (Runner, ExtensionMessage) -> Void
    private let trace: ((String) -> Void)?
    private let input = Pipe(), output = Pipe()
    private let writes = DispatchQueue(label: "app.KeyCrate.extension") // a full pipe blocks this queue, never the deck
    private let engine = Engine(configuration: EngineConfiguration(epochInterruption: true))
    private var cpu = CPUSampler()
    private var pending = 0                       // requests not answered yet
    private var lastActivity = ContinuousClock.now
    private var pressed: ContinuousClock.Instant?  // the last press of one of its keys
    private var inputClosed = false, ended = false

    init(_ ext: Extension, deliver: @escaping (Runner, ExtensionMessage) -> Void, trace: ((String) -> Void)?) {
        self.ext = ext
        self.deliver = deliver
        self.trace = trace
        var buffer = Data()
        output.fileHandleForReading.readabilityHandler = { [self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { // the module returned
                handle.readabilityHandler = nil
                return DispatchQueue.main.async {
                    self.ended = true
                    self.trace?("-- exited")
                }
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                DispatchQueue.main.async { self.received(line) }
            }
        }
        let thread = Thread { [self] in run() }
        thread.name = "extension \(ext.id)"
        thread.stackSize = 4 << 20
        thread.start()
    }

    func send(_ message: [String: Any]) {
        guard !inputClosed, !ended, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        lastActivity = .now
        if message["event"] as? String == "press" { pressed = .now }
        trace?("-> " + String(decoding: data, as: UTF8.self))
        writes.async { [input] in try? input.fileHandleForWriting.write(contentsOf: data + Data([0x0A])) }
    }

    /// The deck closed: no more events. stdin closes once the extension has been quiet for half a second with no request
    /// in flight, so a press can still finish its work (an HTTP call, then another), or 10 seconds after at the latest.
    func finish() {
        closeWhenQuiet(by: .now + .seconds(10))
    }

    /// Opening something and changing the Mac's settings (volume, layout) are for presses: never on their own, when the
    /// deck opens or while KeyCrate readies it. Ten seconds after one leaves room for a request first.
    private var mayChangeThings: Bool { pressed.map { ContinuousClock.now - $0 < .seconds(10) } ?? false }

    private func closeWhenQuiet(by deadline: ContinuousClock.Instant) {
        let quiet = pending == 0 && ContinuousClock.now - lastActivity > .milliseconds(500)
        guard ended || quiet || ContinuousClock.now > deadline else {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in closeWhenQuiet(by: deadline) }
        }
        inputClosed = true
        trace?("-> EOF")
        writes.async { [input] in try? input.fileHandleForWriting.close() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            guard !ended else { return }
            // A module still running traps at its next loop or call. ponytail: one blocked inside a host call
            // (a long sleep) keeps its thread until that call returns.
            engine.epochTicker.increment()
            log.info("extension stopped id=\(self.ext.id, privacy: .public)")
            trace?("!! still running 2 s after EOF: stopped")
        }
    }

    private func run() {
        let start = ContinuousClock.now
        defer { try? output.fileHandleForWriting.close() } // the reader sees EOF
        do {
            guard let file = ext.module else { throw ConfigError(description: "\(ext.id) has no folder") }
            let module = try parseWasm(bytes: Array(try Data(contentsOf: file)))
            var preopens: [WASIBridgeToHost.Preopen] = []
            if let data = ext.data { // its own folder, the only files it can reach
                try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
                preopens.append(.init(guestPath: "/data", hostPath: data.path))
            }
            let wasi = try WASIBridgeToHost(args: [ext.id], environment: Self.environment, preopens: preopens,
                                            stdin: input.fileHandleForReading.fileDescriptor,
                                            stdout: output.fileHandleForWriting.fileDescriptor, stderr: 2)
            defer { try? wasi.close() }
            let store = WasmKit.Store(engine: engine)
            store.resourceLimiter = MemoryCap()
            store.setEpochDeadline(ticksBeyondCurrent: 1) // one tick of the engine stops it, see closeWhenQuiet
            var imports = Imports()
            // No sockets; files only inside /data. Go's runtime needs the file calls even without a folder.
            wasi.link(to: &imports, store: store, capabilities: [.stdio, .fileSystem, .clocks, .random, .process, .environment, .poll])
            let instance = try module.instantiate(store: store, imports: imports)
            let ms = (ContinuousClock.now - start) / .milliseconds(1)
            log.info("extension started id=\(self.ext.id, privacy: .public) ms=\(ms, privacy: .public)")
            let code = try wasi.start(instance)
            log.info("extension exited id=\(self.ext.id, privacy: .public) code=\(code, privacy: .public)")
            if code != 0 { trace?("!! exited with code \(code)") }
        } catch {
            log.error("extension failed id=\(self.ext.id, privacy: .public) reason=\(String(describing: error), privacy: .public)")
            trace?("!! failed: \(error)")
        }
    }

    /// The user's locale, and their decimal separator: few languages compiled to WebAssembly know how to format numbers.
    private static let environment = ["LANG": Locale.current.identifier + ".UTF-8", "KEYCRATE_DECIMAL": Locale.current.decimalSeparator ?? "."]

    private func received(_ line: Data) {
        lastActivity = .now
        trace?("<- " + String(decoding: line, as: UTF8.self))
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            log.error("extension sent a line that isn't a JSON object id=\(self.ext.id, privacy: .public)")
            trace?("!! not a JSON object")
            return
        }
        if let request = object["request"] as? String { return answer(request, object) }
        guard var message = try? JSONDecoder().decode(ExtensionMessage.self, from: line) else {
            trace?("!! neither a request nor a key update: \"key\" is missing")
            return
        }
        if message.open != nil, !mayChangeThings {
            log.error("extension opened without a press id=\(self.ext.id, privacy: .public)")
            trace?("!! \"open\" without a press of one of its keys: ignored")
            message.open = nil
        }
        if message.type != nil, !mayChangeThings || !ext.bundled {
            // ponytail: KeyCrate's own extensions only; a permission in the manifest, shown at install, once another one needs it
            log.error("extension typed without a press, or isn't KeyCrate's own id=\(self.ext.id, privacy: .public)")
            trace?(ext.bundled ? "!! \"type\" without a press of one of its keys: ignored" : "!! \"type\" is for KeyCrate's own extensions: ignored")
            message.type = nil
        }
        deliver(self, message)
    }

    /// Requests are the extension's only way out of its sandbox. Each answer is an event on stdin with the request's id.
    private func answer(_ request: String, _ object: [String: Any]) {
        var reply: [String: Any] = ["event": "response", "id": object["id"] ?? NSNull()]
        switch request {
        case "system":
            reply.merge(SystemNumbers.read(volume: object["volume"] as? String, cpu: &cpu)) { $1 }
        case "audio" where mayChangeThings || ["step", "volume", "muted"].allSatisfy({ object[$0] == nil }):
            if let step = object["step"] as? Double { Volume.step(Float(step)) }
            if let volume = object["volume"] as? Double { Volume.level = Float(volume) }
            if object["muted"] as? String == "toggle" { Volume.muted.toggle() } else if let muted = object["muted"] as? Bool { Volume.muted = muted }
            reply.merge(["volume": Double(Volume.level), "muted": Volume.muted]) { $1 }
        case "input" where mayChangeThings || object["select"] == nil:
            if let source = object["select"] as? String { Input.select(source == "next" ? nil : source) }
            reply.merge(["name": Input.currentName, "source": Input.currentID]) { $1 }
        case "audio", "input":
            reply["error"] = "Only a press of one of your keys may change the \(request == "audio" ? "volume" : "keyboard layout")."
            trace?("!! \(request) changed without a press of one of its keys: refused")
        case "http":
            pending += 1
            return HTTP.perform(object, allowed: ext.network ?? []) { [self] answer in
                DispatchQueue.main.async { [self] in
                    pending -= 1
                    lastActivity = .now
                    send(reply.merging(answer) { $1 })
                }
            }
        default:
            reply["error"] = "KeyCrate has no request \"\(request)\". Requests: system, http, audio, input."
        }
        send(reply)
    }
}

/// 256 MB of memory per extension, so a leaking one can't take KeyCrate's. Growing past it fails inside the module.
private final class MemoryCap: ResourceLimiter {
    func limitMemoryGrowth(to desired: Int) throws -> Bool { desired <= 256 << 20 }
}

/// HTTP for extensions, only to the hosts their manifest lists under "network". Text bodies only.
enum HTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral // nothing shared between extensions: no cookies, no cache
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    static func perform(_ object: [String: Any], allowed: [String], done: @escaping ([String: Any]) -> Void) {
        guard let url = (object["url"] as? String).flatMap(URL.init(string:)) else { return done(["error": "\"url\" is missing or not a URL"]) }
        guard allows(url, allowed) else {
            return done(["error": "\(url.host() ?? url.absoluteString) isn't in the manifest's \"network\" list"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = (object["method"] as? String)?.uppercased() ?? "GET"
        for (name, value) in object["headers"] as? [String: String] ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = (object["body"] as? String).map { Data($0.utf8) }
        request.timeoutInterval = min(max(object["timeout"] as? Double ?? 10, 0.5), 10) // seconds, e.g. short to probe addresses
        let task = session.dataTask(with: request) { data, response, error in
            guard let data, let response = response as? HTTPURLResponse else {
                return done(["error": error?.localizedDescription ?? "no response"])
            }
            guard data.count <= 4 << 20 else { return done(["error": "the response is over 4 MB"]) }
            done(["status": response.statusCode, "body": String(decoding: data, as: UTF8.self),
                  "headers": response.allHeaderFields.reduce(into: [String: String]()) { $0["\($1.key)".lowercased()] = "\($1.value)" }])
        }
        task.delegate = Redirects(allowed: allowed)
        task.resume()
    }

    /// Whether an extension may reach `url`: its "network" list names the host, a parent domain as "*.example.com",
    /// or "local" for this Mac's network (private IPv4 addresses and .local names, not this Mac itself).
    static func allows(_ url: URL, _ allowed: [String]) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return false }
        return allowed.contains { entry in
            let entry = entry.lowercased()
            if entry == "local" { return isLocal(host) }
            if entry.hasPrefix("*.") { return host.hasSuffix(entry.dropFirst()) }
            return host == entry
        }
    }

    private static func isLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let parts = labels.compactMap { UInt8($0) }
        guard labels.count == 4, parts.count == 4 else { return false } // ponytail: IPv4 only; IPv6 link-local when a device needs it
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 169 && parts[1] == 254)
    }

    /// A redirect counts as a new request: it may only go where the manifest allows.
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let allowed: [String]
        init(allowed: [String]) { self.allowed = allowed }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map { HTTP.allows($0, allowed) } == true ? request : nil)
        }
    }
}

/// CPU, memory and free space, for the "system" request.
enum SystemNumbers {
    static func read(volume: String?, cpu: inout CPUSampler) -> [String: Any] {
        var numbers: [String: Any] = ["memory": memory(), "disk": disk(volume ?? "/") ?? NSNull()]
        if let usage = cpu.usage() { numbers["cpu"] = usage }
        return numbers
    }

    /// "Memory Used" as Activity Monitor counts it: app memory + wired + compressed.
    private static func memory() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        _ = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        let pages = UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return Double(pages * UInt64(vm_kernel_page_size)) / Double(ProcessInfo.processInfo.physicalMemory)
    }

    /// Free space as Finder counts it: purgeable space is free. Nil when nothing is mounted there.
    private static func disk(_ path: String) -> [String: Int64]? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard FileManager.default.fileExists(atPath: path),
              let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let free = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map({ Int64($0) }) else { return nil }
        return ["free": free, "total": Int64(total)]
    }
}

/// Share of CPU time spent busy since the previous sample, at most four samples a second: requests that come
/// together, one per volume, get the same number.
struct CPUSampler {
    private var last = (busy: UInt64(0), total: UInt64(0), at: ContinuousClock.now)
    private var value: Double?

    init() { last = Self.sample() }

    mutating func usage() -> Double? {
        let now = Self.sample()
        if now.at - last.at >= .milliseconds(250), now.total > last.total {
            value = Double(now.busy - last.busy) / Double(now.total - last.total)
            last = now
        }
        return value
    }

    private static func sample() -> (busy: UInt64, total: UInt64, at: ContinuousClock.Instant) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        let (user, system, idle, nice) = (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1), UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
        return (user + system + nice, user + system + idle + nice, .now)
    }
}
