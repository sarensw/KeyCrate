// KeyCrate extension: live CPU and memory usage on a key.
// Protocol (.claude/skills/keycrate-extension/SKILL.md): one JSON object per line on stdin, one per line on stdout.
import Foundation

var keys: [String: String] = [:]  // deck key → action id ("cpu" or "memory")
var lastTicks = cpuTicks()

/// Unbuffered on purpose: print() buffers when stdout is a pipe, so updates would arrive late.
func send(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    FileHandle.standardOutput.write(data + Data([0x0A]))
}

func cpuTicks() -> (busy: UInt64, total: UInt64) {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
    }
    let (user, system, idle, nice) = (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1), UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
    return (user + system + nice, user + system + idle + nice)
}

/// Share of CPU time spent busy since the last call.
func cpuUsage() -> Double {
    let now = cpuTicks()
    defer { lastTicks = now }
    guard now.total > lastTicks.total else { return 0 }
    return Double(now.busy - lastTicks.busy) / Double(now.total - lastTicks.total)
}

/// "Memory Used" as Activity Monitor counts it: app memory + wired + compressed.
func memoryUsage() -> Double {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    _ = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    let pages = UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
    return Double(pages * UInt64(vm_kernel_page_size)) / Double(ProcessInfo.processInfo.physicalMemory)
}

func update() {
    let values = ["cpu": cpuUsage(), "memory": memoryUsage()]
    for (key, action) in keys {
        guard let value = values[action] else { continue }
        send(["key": key, "title": "\(Int((value * 100).rounded()))%", "level": value])
    }
}

func handle(_ line: String) {
    guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let key = event["key"] as? String, let action = event["action"] as? String else { return }
    switch event["event"] as? String {
    case "appear":
        keys[key] = action
    case "press":
        send(["key": key, "open": "/System/Applications/Utilities/Activity Monitor.app"])
    default:
        break
    }
}

// stdin closes when the deck closes: that's the signal to quit, after handling what's queued (a press).
DispatchQueue.global().async {
    while let line = readLine() { DispatchQueue.main.async { handle(line) } }
    DispatchQueue.main.async { exit(0) }
}
let timer = Timer(fire: Date().addingTimeInterval(0.4), interval: 1, repeats: true) { _ in update() }
RunLoop.main.add(timer, forMode: .common)
RunLoop.main.run()
