import AppKit
import Carbon.HIToolbox
import Observation
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "config")

/// A physical keyboard: rows of keys, sizes in key units (1 = a letter key).
/// Partners ship one of these per keyboard; Settings credits the `author`.
struct Layout: Decodable {
    var name: String
    var type: String?     // "ansi", "iso" or "jis": how KeyCrate tells your keyboards apart
    var author: String?
    var rows: [[Key]]

    var keys: [Key] { rows.flatMap { $0.flatMap { $0.stack ?? [$0] } } }

    /// Keys are named by their legend, so a config reads like the keyboard.
    func code(for label: String) -> Int? {
        keys.first { $0.label?.lowercased() == label.lowercased() }?.code
    }
}

struct Key: Decodable {
    var label: String?
    var code: Int?        // macOS virtual key code; nil = nothing to trigger (Touch ID, layer keys)
    var width: Double?
    var gap: Double?      // empty space before the key, in key units (split keyboards)
    var stack: [Key]?     // half-height keys sharing one slot (↑ over ↓)

    /// Esc closes the deck; modifiers and caps lock never arrive as key presses.
    var isAssignable: Bool { code.map { !(53...63).contains($0) } ?? false }
}

struct KeyAction: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case open, volumeUp, volumeDown, mute, input, shell, ext = "extension" }
    var action: Kind
    var target: String?   // open: path or URL · input: input source ID (empty = next) · shell: zsh command · extension: "<id>/<action>"
    var title: String?
    var settings: [String: String]?  // extension actions only, as the manifest declares them

    var extensionRef: (id: String, action: String)? {
        guard action == .ext, let target, let slash = target.firstIndex(of: "/") else { return nil }
        return (String(target[..<slash]), String(target[target.index(after: slash)...]))
    }
}

/// A folder with manifest.json and an executable that KeyCrate runs while the deck is open.
/// Protocol: .claude/skills/keycrate-extension/SKILL.md.
struct Extension: Decodable {
    struct Action: Decodable {
        var id: String
        var name: String
        var symbol: String?
        var settings: [Setting]?
    }
    struct Setting: Decodable {
        var key: String
        var title: String
    }
    var id: String
    var name: String
    var version: String
    var author: String?
    var description: String?
    var executable: String
    var actions: [Action]
    var folder: URL?            // where it was found, not part of the manifest

    func action(_ id: String) -> Action? { actions.first { $0.id == id } }
}

/// What an extension says about one of its keys. Omitted fields keep their value.
struct ExtensionMessage: Decodable {
    var key: String
    var title: String?
    var symbol: String?
    var level: Double?
    var open: String?           // ask KeyCrate to open an app, file or URL (works from a sandbox)
}

struct Live: Equatable {
    var title: String?
    var symbol: String?
    var level: Double?
}

struct Config: Codable, Equatable {
    var hotkey = "cmd+space"
    var keyboard = "macbook-pro-us"      // the default, shown when KeyCrate can't tell
    var keyboards: [String] = []         // the keyboards you own; the deck follows the one you type on
    var size = 54.0                      // key size in points
    var hideUnassigned = false
    var silent = false                   // one empty key instead of the keyboard, for keys you know by heart
    var registry: String?                // marketplace index.json URL
    var keys: [String: KeyAction] = [:]  // by legend, lowercased

    /// "cmd+opt+space" → Carbon key code and modifier mask.
    func parsedHotkey(in layout: Layout) -> (code: UInt32, modifiers: UInt32)? {
        var modifiers = 0
        var code: Int?
        for part in hotkey.lowercased().split(separator: "+") {
            switch part {
            case "cmd", "command": modifiers |= cmdKey
            case "opt", "option", "alt": modifiers |= optionKey
            case "ctrl", "control": modifiers |= controlKey
            case "shift": modifiers |= shiftKey
            default: code = layout.code(for: String(part))
            }
        }
        return code.map { (UInt32($0), UInt32(modifiers)) }
    }

    /// Actions by key code on this keyboard. Legends it doesn't have (Ü on a US board) are skipped.
    func actions(in layout: Layout) -> [Int: KeyAction] {
        var byCode: [Int: KeyAction] = [:]
        for (label, action) in keys {
            if let code = layout.code(for: label) { byCode[code] = action }
        }
        return byCode
    }

    /// The keyboard to show while you type on one of this physical type.
    // ponytail: ANSI/ISO/JIS only, so two keyboards of one type look alike (the first listed wins).
    // Upgrade: the IOHID device of the last key event, at the price of the Input Monitoring prompt.
    func keyboard(typing type: String?, types: [String: String]) -> String {
        guard let type else { return keyboard }
        let matches = keyboards.filter { types[$0] == type }
        return matches.contains(keyboard) ? keyboard : matches.first ?? keyboard
    }
}

extension Config {
    /// Missing fields fall back to the defaults, so older or hand-trimmed files keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? defaults.hotkey
        keyboard = try c.decodeIfPresent(String.self, forKey: .keyboard) ?? defaults.keyboard
        keyboards = try c.decodeIfPresent([String].self, forKey: .keyboards) ?? defaults.keyboards
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? defaults.size
        hideUnassigned = try c.decodeIfPresent(Bool.self, forKey: .hideUnassigned) ?? defaults.hideUnassigned
        silent = try c.decodeIfPresent(Bool.self, forKey: .silent) ?? defaults.silent
        registry = try c.decodeIfPresent(String.self, forKey: .registry)
        let keys = try c.decodeIfPresent([String: KeyAction].self, forKey: .keys) ?? [:]
        self.keys = Dictionary(keys.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }
}

struct ConfigError: Error, CustomStringConvertible {
    var description: String
}

/// config.json plus every known keyboard. Shared by the deck and Settings.
@Observable final class Store {
    var config = Config()
    var layouts: [String: Layout] = [:]        // by file name
    var extensions: [String: Extension] = [:]  // by manifest id
    var error: String?                         // config unreadable: shown, and saving stays off

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/keycrate")
    static var configURL: URL { dir.appending(path: "config.json") }
    static var extensionsDir: URL { dir.appending(path: "extensions") }

    /// Re-reads everything. Layouts are the bundled ones, overridden by ~/.config/keycrate/layouts.
    func load() {
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: Self.configURL.path), let seed = Bundle.main.url(forResource: "config", withExtension: "json") {
                try fm.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                try fm.copyItem(at: seed, to: Self.configURL)
                log.info("seeded config path=\(Self.configURL.path, privacy: .public)")
            }
            var layouts: [String: Layout] = [:]
            for dir in [Bundle.main.resourceURL?.appending(path: "layouts"), Self.dir.appending(path: "layouts")] {
                guard let dir, let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
                for url in files where url.pathExtension == "json" {
                    layouts[url.deletingPathExtension().lastPathComponent] = try Self.decode(Layout.self, from: url)
                }
            }
            config = try Self.decode(Config.self, from: Self.configURL)
            self.layouts = layouts
            extensions = Self.loadExtensions()
            error = nil
        } catch {
            self.error = "\(error)"
            log.error("config failed reason=\("\(error)", privacy: .public)")
        }
    }

    /// Bundled extensions, then ~/.config/keycrate/extensions (same id wins). A broken manifest only skips that one.
    private static func loadExtensions() -> [String: Extension] {
        var found: [String: Extension] = [:]
        for dir in [Bundle.main.resourceURL?.appending(path: "Extensions"), extensionsDir] {
            guard let dir, let folders = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for folder in folders {
                do {
                    var ext = try decode(Extension.self, from: folder.appending(path: "manifest.json"))
                    ext.folder = folder
                    found[ext.id] = ext
                } catch {
                    log.error("extension skipped folder=\(folder.lastPathComponent, privacy: .public) reason=\("\(error)", privacy: .public)")
                }
            }
        }
        return found
    }

    func save() {
        guard error == nil else { return } // never overwrite a file we couldn't read
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(config).write(to: Self.configURL, options: .atomic)
        } catch {
            log.error(error)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch let error as DecodingError {
            throw ConfigError(description: "\(url.lastPathComponent): \(describe(error))")
        }
    }

    /// DecodingError's own description is a wall of nested enums; keep the path and the reason.
    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .dataCorrupted(let c), .keyNotFound(_, let c), .typeMismatch(_, let c), .valueNotFound(_, let c):
            let path = c.codingPath.map(\.stringValue).joined(separator: ".")
            let detail = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return [path, detail ?? c.debugDescription].filter { !$0.isEmpty }.joined(separator: ": ")
        @unknown default:
            return "\(error)"
        }
    }
}

struct SystemState {
    var volume: Float = 0
    var muted = false
    var inputName = ""

    static func read() -> SystemState {
        SystemState(volume: Volume.level, muted: Volume.muted, inputName: Input.currentName)
    }
}

/// What the deck panel shows right now.
@Observable final class Deck {
    var keyboard = ""                    // id of the layout on screen
    var layout = Layout(name: "", rows: [])
    var actions: [Int: KeyAction] = [:]
    var unit = 54.0
    var hideUnassigned = false
    var silent = false
    var pressed: Int?                    // silent mode: the key the shelf shows
    var system = SystemState()
    var extensions: [String: Extension] = [:]
    var live: [String: Live] = [:]       // what extensions reported, by key legend
    var hotkey = ""
    var message: String?

    /// Silent mode shows one slot instead of the keyboard, unless there is something to say.
    var showsShelf: Bool { silent && message == nil }
}
