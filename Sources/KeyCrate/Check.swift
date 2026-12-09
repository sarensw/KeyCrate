import Foundation

/// `keycrate check <folder>`: runs an extension the way the deck does, prints every line in both directions, and says
/// what's wrong. For extension authors and their AI assistants; it needs no running KeyCrate.
enum Check {
    static func run(_ args: [String]) -> Int32 {
        var folder: String?
        var press: String?
        var settings: [String: String] = [:]
        var rest = args[...]
        while let arg = rest.popFirst() {
            guard arg.hasPrefix("--") else { folder = arg; continue }
            guard let value = rest.popFirst() else { return fail("\(arg) needs a value.") }
            if arg == "--press" { press = value } else { settings[String(arg.dropFirst(2))] = value }
        }
        guard let folder else { return fail(Command.usage) }
        let url = URL(fileURLWithPath: folder).standardizedFileURL
        var ext: Extension
        do {
            ext = try Store.decode(Extension.self, from: url.appending(path: "manifest.json"))
        } catch {
            return fail("\(error)")
        }
        ext.folder = url
        ext.data = Store.dataDir.appending(path: ext.id) // the folder it gets in KeyCrate too, so what it saved is there
        var problems = manifestProblems(ext)
        if let press, ext.action(press) == nil { problems.append("--press \(press): the manifest has no action with that id") }
        guard let module = ext.module, let size = try? module.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return report(problems + ["No plugin.wasm next to manifest.json. Build it for wasm32-wasip1 and name it plugin.wasm."])
        }
        print("\(ext.name) \(ext.version) (\(ext.id)), plugin.wasm \(size / 1024) KB, network: \(ext.network?.joined(separator: ", ") ?? "none")")

        let host = ExtensionHost()
        let start = ContinuousClock.now
        var keys: [String: String] = [:]   // deck key → action id
        var replied = false, exited = false
        host.trace = { line in
            let ms = (ContinuousClock.now - start) / .milliseconds(1)
            print(String(format: "%6.0f ms  ", ms) + line)
            if line.hasPrefix("!! ") { problems.append(String(line.dropFirst(3))) }
            if line == "-- exited" { exited = true }
        }
        host.onMessage = { _, message in
            replied = true
            if keys[message.key] == nil { problems.append("A line for key \"\(message.key)\", but no key with that name showed one of its actions") }
            if let open = message.open { print("          (KeyCrate would open \(open))") }
            if let text = message.type { print("          (KeyCrate would type \(text))") }
        }
        // What the deck does: appear for each key, a tick every second, maybe a press, then EOF once the deck is gone.
        for (index, action) in ext.actions.enumerated() {
            let key = String(UnicodeScalar(UInt8(97 + index % 26))) // a, b, c…
            keys[key] = action.id
            host.send(ext, ["event": "appear", "key": key, "action": action.id, "settings": settings])
        }
        wait(0.4)
        host.tick()
        wait(1)
        host.tick()
        wait(0.6)
        if let press, let key = keys.first(where: { $0.value == press })?.key {
            host.send(ext, ["event": "press", "key": key, "action": press, "settings": settings])
            wait(1)
        }
        if !replied { problems.append("No key update came back. Answer appear or tick with a line like {\"key\":\"a\",\"title\":\"Hi\"}.") }
        host.stopAll()
        let deadline = Date().addingTimeInterval(15)
        while !exited, Date() < deadline { wait(0.05) }
        if !exited { problems.append("It didn't end after EOF. Return from main when stdin ends.") }
        return report(problems)
    }

    /// What KeyCrate and the marketplace need from manifest.json.
    static func manifestProblems(_ ext: Extension) -> [String] {
        var problems: [String] = []
        if ext.id.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+$"#, options: .regularExpression) == nil {
            problems.append("id \"\(ext.id)\" should be reverse-DNS in lowercase, like com.example.battery")
        }
        if ext.name.isEmpty || ext.version.isEmpty { problems.append("name and version can't be empty") }
        if ext.actions.isEmpty { problems.append("actions is empty: an extension needs at least one action for a key") }
        if Set(ext.actions.map(\.id)).count != ext.actions.count { problems.append("two actions have the same id") }
        for setting in ext.actions.flatMap({ $0.settings ?? [] }) where ![nil, "app", "emoji", "input", "volume"].contains(setting.type) {
            problems.append("setting \(setting.key): type \"\(setting.type ?? "")\" doesn't exist. Leave it out for a text field, or use \"app\", \"emoji\", \"input\" or \"volume\".")
        }
        for action in ext.actions where action.color.map({ $0.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) == nil }) == true {
            problems.append("action \(action.id): color \"\(action.color ?? "")\" should be like #1E7F3B")
        }
        for host in ext.network ?? [] where host.contains("/") || host.contains(":") || host.isEmpty {
            problems.append("network: \"\(host)\" should be a host name like api.example.com, *.example.com or local, not a URL")
        }
        return problems
    }

    private static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private static func report(_ problems: [String]) -> Int32 {
        guard !problems.isEmpty else {
            print("OK")
            return 0
        }
        print("Problems:")
        for problem in problems { print("- \(problem)") }
        return 1
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
