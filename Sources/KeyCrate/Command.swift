import AppKit
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "command")

/// The `keycrate` command line, for you and for AI assistants (the keycrate skill). It is the app's own binary:
/// `KeyCrate.app/Contents/MacOS/KeyCrate set o system-stats/cpu`. The running app does the work, so the config has one
/// writer and installing an extension always waits for your OK in KeyCrate.
enum Command {
    static let names: Set<String> = ["keys", "set", "clear", "decks", "import", "show", "extensions", "search", "install", "guide", "check", "help"]
    private static let app = Bundle.main.bundleIdentifier ?? "app.KeyCrate" // a Debug build has its own
    private static let request = Notification.Name(app + ".command")
    private static let reply = Notification.Name(app + ".reply")

    static let usage = """
        keycrate keys [--level <id>]           what each key of your deck does
        keycrate set <key> <action> [<target>] [--title <t>] [--color <#RRGGBB>] [--symbol <SF Symbol>] [--level <id>] [--<setting> <value>]
            <extension>/<action> (see: keycrate extensions), e.g. apps/open --app <path> · links/open --url <URL> · audio/up
            · audio/down · audio/mute · keyboard-layout/switch [--layout <input source id>] · emoji/emoji --emoji <emoji> · emoji/type --text <text>
            short for those: open <app, file or URL> · volumeUp · volumeDown · mute · input [<input source id>] · emoji <emoji> · text <text>
            shell <command> · goToFolder · level <id> · nextLevel · previousLevel · back
        keycrate clear <key> [--level <id>]
        keycrate decks                         every deck, and which one your keyboard shows
        keycrate import <file>                 a new deck from a KeyCrate layout or keyboard-layout-editor.com JSON
        keycrate show <deck>                   show this deck on the keyboard you type on
        keycrate extensions                    installed extensions, their actions and settings
        keycrate search [<words>]              extensions in the marketplace
        keycrate install <id>                  waits for your OK in KeyCrate
        keycrate guide                         how to build an extension: give this to your AI assistant
        keycrate check <folder> [--press <action>] [--<setting> <value>]
                                               runs the extension in that folder like the deck does, and says what's wrong
        """

    // MARK: Terminal side

    /// Sends the command to the running app and prints its answer. Returns the exit code.
    static func send(_ args: [String]) -> Int32 {
        switch args.first { // these need no running app
        case "help":
            print(usage)
            return 0
        case "guide":
            guard let url = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "keycrate-extension"),
                  let guide = try? String(contentsOf: url, encoding: .utf8) else {
                FileHandle.standardError.write(Data("The guide is missing from this build of KeyCrate.\n".utf8))
                return 1
            }
            print(guide)
            return 0
        case "check":
            return Check.run(Array(args.dropFirst()))
        default:
            break
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: app).contains(where: { $0.processIdentifier != getpid() }) else {
            FileHandle.standardError.write(Data("KeyCrate isn't running. Open it first: open -a KeyCrate\n".utf8))
            return 1
        }
        var args = args
        if args.first == "import", args.count > 1 { args[1] = URL(fileURLWithPath: args[1]).path } // the app runs elsewhere
        final class Answer { var code: Int32?; var output = "" }
        let answer = Answer()
        let id = UUID().uuidString
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(forName: reply, object: id, queue: nil) { note in
            answer.output = note.userInfo?["output"] as? String ?? ""
            answer.code = (note.userInfo?["code"] as? Int).map(Int32.init) ?? 1
        }
        // Addressed to the KeyCrate of this home folder: a test copy with its own home never touches yours.
        center.postNotificationName(request, object: id, userInfo: ["args": args, "home": Store.dir.path], deliverImmediately: true)
        // Installing waits for you to click; everything else answers right away.
        let deadline = Date().addingTimeInterval(args.first == "install" ? 600 : 10)
        while answer.code == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        center.removeObserver(observer)
        guard let code = answer.code else {
            FileHandle.standardError.write(Data("KeyCrate didn't answer in time. If a dialog was open, the change may still apply: check with keycrate keys.\n".utf8))
            return 1
        }
        let out = answer.output.hasSuffix("\n") || answer.output.isEmpty ? answer.output : answer.output + "\n"
        (code == 0 ? FileHandle.standardOutput : FileHandle.standardError).write(Data(out.utf8))
        return code
    }

    // MARK: App side

    static func listen(store: Store) {
        DistributedNotificationCenter.default().addObserver(forName: request, object: nil, queue: .main) { note in
            guard let id = note.object as? String, let args = note.userInfo?["args"] as? [String],
                  note.userInfo?["home"] as? String == Store.dir.path else { return }
            log.info("command name=\(args.first ?? "", privacy: .public)") // never the arguments: they can be your text
            Task { @MainActor in
                let (code, output) = await run(args, store: store)
                DistributedNotificationCenter.default().postNotificationName(reply, object: id, userInfo: ["code": code, "output": output],
                                                                             deliverImmediately: true)
            }
        }
    }

    @MainActor static func run(_ args: [String], store: Store) async -> (Int, String) {
        var positional: [String] = []
        var options: [String: String] = [:]
        var rest = args.dropFirst()[...]
        do {
            while let arg = rest.popFirst() {
                guard arg.hasPrefix("--") else { positional.append(arg); continue }
                guard let value = rest.popFirst() else { throw ConfigError(description: "\(arg) needs a value.") }
                options[String(arg.dropFirst(2))] = value
            }
            // What's on disk now, so a hand edit since the last deck isn't saved over; nothing changes while it doesn't parse.
            store.load()
            if let error = store.error { throw ConfigError(description: "config.json has an error, so KeyCrate changes nothing: \(error)") }
            switch args.first {
            case "keys": return (0, try keys(store, level: options["level"]))
            case "set": return (0, try set(positional, options, store))
            case "clear": return (0, try set(positional.prefix(1) + ["clear"], options, store))
            case "decks": return (0, decks(store))
            case "import": return (0, try importDeck(positional.first, store))
            case "show": return (0, try show(positional.first, store))
            case "extensions": return (0, extensions(store))
            case "search": return (0, try await search(positional, store))
            case "install": return try await install(positional.first, store)
            default: return (1, usage)
            }
        } catch {
            return (1, "\(error)")
        }
    }

    /// The deck for the keyboard you type on, labeled in your language.
    @MainActor private static func deck(_ store: Store) throws -> (id: String, layout: Layout) {
        let id = store.config.deckShown(on: store.config.keyboard(typing: KeyboardType.current, types: store.layouts.compactMapValues(\.type)))
        guard let file = store.layouts[id] else { throw ConfigError(description: "No deck \(id)") }
        return (id, DeckLabels.layout(file, settings: store.config.deck(id)))
    }

    @MainActor private static func keys(_ store: Store, level: String?) throws -> String {
        let (id, layout) = try deck(store)
        if let level, store.config.level(level) == nil { throw ConfigError(description: "No level \(level). Levels: \(store.config.levels.map(\.id).joined(separator: ", "))") }
        let actions = store.config.actions(in: layout, level: level)
        let lines = layout.placed.compactMap { placed -> String? in
            guard placed.key.isAssignable, let label = placed.key.label, let code = placed.key.code else { return nil }
            return "\(label.uppercased())\t" + (actions[code].map { describe($0, store) } ?? "free")
        }
        return (["\(store.name(id)), the deck of the keyboard you type on" + (level.map { ", level \($0)" } ?? "")] + lines).joined(separator: "\n")
    }

    @MainActor private static func set(_ positional: [String], _ options: [String: String], _ store: Store) throws -> String {
        guard positional.count >= 2 else { throw ConfigError(description: usage) }
        let label = positional[0].lowercased()
        guard store.layouts.values.contains(where: { $0.code(for: label) != nil }) || (try? deck(store).layout.code(for: label)) != nil else {
            throw ConfigError(description: "No key \(label.uppercased()) on any deck. See: keycrate keys")
        }
        let kind = positional[1]
        let target = positional.dropFirst(2).joined(separator: " ")
        var action: KeyAction?
        var known: Set<String> = ["title", "color", "symbol", "level"]
        if kind == "clear" {
            action = nil
        } else if let slash = kind.firstIndex(of: "/") {
            // The full id or its last part: system-stats/cpu is app.keycrate.system-stats/cpu.
            let name = String(kind[..<slash])
            guard let ext = store.extensions[name] ?? store.extensions.values.first(where: { $0.id.hasSuffix("." + name) }),
                  let act = ext.action(String(kind[kind.index(after: slash)...])) else {
                throw ConfigError(description: "No extension action \(kind). See: keycrate extensions")
            }
            let settings = Set(act.settings?.map(\.key) ?? [])
            known.formUnion(settings)
            action = KeyAction(action: .ext, target: "\(ext.id)/\(act.id)")
            let given = options.filter { settings.contains($0.key) }
            action?.settings = given.isEmpty ? nil : given
        } else if let moved = KeyAction.moved(kind, target: target) { // open, volumeUp…: the bundled extensions' actions now
            if ["open", "text"].contains(kind), target.isEmpty { throw ConfigError(description: "\(kind) needs a target.\n\(usage)") }
            action = moved
        } else {
            guard let k = KeyAction.Kind(rawValue: kind), k != .ext else {
                throw ConfigError(description: "Unknown action \(kind).\n\(usage)")
            }
            if [.shell, .level].contains(k), target.isEmpty { throw ConfigError(description: "\(kind) needs a target.\n\(usage)") }
            if k == .level, store.config.level(target) == nil { throw ConfigError(description: "No level \(target).") }
            action = KeyAction(action: k, target: target.isEmpty ? nil : target)
        }
        if let unknown = options.keys.first(where: { !known.contains($0) }) { throw ConfigError(description: "Unknown option --\(unknown).") }
        action?.title = options["title"]
        action?.color = options["color"]
        action?.symbol = options["symbol"]
        if let level = options["level"] {
            guard let i = store.config.levels.firstIndex(where: { $0.id == level }) else { throw ConfigError(description: "No level \(level).") }
            store.config.levels[i].keys[label] = action
        } else {
            store.config.keys[label] = action
        }
        guard store.save() else { throw ConfigError(description: "KeyCrate couldn't save config.json.") }
        return "\(label.uppercased()): " + (action.map { describe($0, store) } ?? "free")
    }

    /// The keyboard you type on, as KeyCrate tells keyboards apart.
    @MainActor private static func typing(_ store: Store) -> String {
        store.config.keyboard(typing: KeyboardType.current, types: store.layouts.compactMapValues(\.type))
    }

    @MainActor private static func decks(_ store: Store) -> String {
        let shown = store.config.deckShown(on: typing(store))
        return store.deckIDs.map { id in
            "\(id)\t\(store.name(id))" + (store.isOwn(id) ? ", yours" : "") + (id == shown ? " (shown on the keyboard you type on)" : "")
        }.joined(separator: "\n")
    }

    @MainActor private static func importDeck(_ path: String?, _ store: Store) throws -> String {
        guard let path else { throw ConfigError(description: usage) }
        let url = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: url)
        let layout = try (try? JSONDecoder().decode(Layout.self, from: data))
            ?? KLE.layout(data, name: url.deletingPathExtension().lastPathComponent, labels: KeyLabels.labels(keyboard: .ansi))
        let id = store.addDeck(layout.normalized())
        let keys = layout.placed.compactMap { $0.key.label?.uppercased() }.joined(separator: " ")
        return "Added deck \(id): \(layout.name), keys \(keys). Show it with: keycrate show \(id)"
    }

    @MainActor private static func show(_ id: String?, _ store: Store) throws -> String {
        guard let id, store.layouts[id] != nil else { throw ConfigError(description: "No deck \(id ?? ""). See: keycrate decks") }
        let keyboard = typing(store)
        store.config.shows[keyboard] = id == keyboard ? nil : id
        guard store.save() else { throw ConfigError(description: "KeyCrate couldn't save config.json.") }
        return "\(store.name(keyboard)) shows \(store.name(id))"
    }

    @MainActor private static func extensions(_ store: Store) -> String {
        let lines = store.extensions.values.sorted { $0.name < $1.name }.flatMap { ext in
            ["\(ext.name) \(ext.version) (\(ext.id))"] + ext.actions.map { act in
                "  \(ext.id)/\(act.id)\t\(act.name)" + (act.settings ?? []).map { " --\($0.key) <\($0.title)>" }.joined()
            }
        }
        return lines.isEmpty ? "No extensions installed. See: keycrate search" : lines.joined(separator: "\n")
    }

    @MainActor private static func listings(_ store: Store) async throws -> [Listing] {
        try await Marketplace.listings(from: Marketplace.registry(store.config))
    }

    @MainActor private static func search(_ words: [String], _ store: Store) async throws -> String {
        let found = try await listings(store).filter { listing in
            let text = [listing.id, listing.name, listing.description ?? ""].joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0.lowercased()) }
        }
        return found.isEmpty ? "Nothing found." : found.map { listing in
            "\(listing.id)\t\(listing.name) \(listing.version)" + (listing.author.map { " by \($0)" } ?? "")
                + (store.extensions[listing.id] != nil ? " (installed)" : "") + (listing.description.map { ": \($0)" } ?? "")
        }.joined(separator: "\n")
    }

    /// Only after you click Install, whoever asked.
    @MainActor private static func install(_ id: String?, _ store: Store) async throws -> (Int, String) {
        guard let id, let listing = try await listings(store).first(where: { $0.id == id }) else {
            throw ConfigError(description: "No extension \(id ?? "") in the marketplace. See: keycrate search")
        }
        let alert = NSAlert()
        alert.messageText = "Install \(listing.name)?"
        alert.informativeText = "Something asked KeyCrate to install this extension\(listing.author.map { " by \($0)" } ?? ""), "
            + "for example your AI assistant through the keycrate command. It runs sealed off inside KeyCrate"
            + (Extension.reach(listing.network).map { " and can connect to \($0)." } ?? " and can't connect to anything.")
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Don't Install")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else {
            log.info("install declined id=\(id, privacy: .public)")
            return (1, "Not installed: the user said no.")
        }
        try await Marketplace.install(listing)
        store.load()
        return (0, "Installed \(listing.name) \(listing.version)")
    }

    @MainActor private static func describe(_ action: KeyAction, _ store: Store) -> String {
        let what: String = switch action.action {
        case .goToFolder, .back, .nextLevel, .previousLevel: action.action.rawValue
        case .shell: "shell \(action.target ?? "")"
        case .level: "level \(action.target ?? "")"
        case .ext:
            if let ref = action.extensionRef, let ext = store.extensions[ref.id], let act = ext.action(ref.action) {
                "\(ext.id)/\(act.id) (\(act.name), \(ext.name))" + (action.settings ?? [:]).sorted { $0.key < $1.key }
                    .map { " --\($0.key) " + ($0.value.contains(" ") ? "\"\($0.value)\"" : $0.value) }.joined() // like you'd type it
            } else {
                "\(action.target ?? "") (not installed)"
            }
        }
        return what + (action.title.map { ", titled \($0)" } ?? "")
    }
}
