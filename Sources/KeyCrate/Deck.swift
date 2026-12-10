import AppKit
import Carbon.HIToolbox
import Observation
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "config")

/// A keyboard or any other deck shape, in key units (1 = a letter key).
/// Either `rows` (keys left to right, like a physical keyboard) or `keys` with their own x and y (any shape).
/// Partners ship one of these per keyboard; Settings credits the `author`.
struct Layout: Decodable, Equatable {
    var name: String
    var type: String?     // "ansi", "iso" or "jis": how KeyCrate tells your keyboards apart
    var author: String?
    var rows: [[Key]] = []
    /// Every key with its place, from the top left, in key units.
    var placed: [PlacedKey] = []

    init(name: String, rows: [[Key]]) {
        self.name = name
        self.rows = rows
        placed = Self.place(rows)
    }

    init(from decoder: Decoder) throws {
        enum Field: String, CodingKey { case name, type, author, rows, keys }
        let c = try decoder.container(keyedBy: Field.self)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        rows = try c.decodeIfPresent([[Key]].self, forKey: .rows) ?? []
        let free = try c.decodeIfPresent([Key].self, forKey: .keys) ?? []
        placed = Self.place(rows) + free.map { PlacedKey(key: $0, x: $0.x ?? 0, y: $0.y ?? 0) }
    }

    var keys: [Key] { placed.map(\.key) }

    /// Keys are named by their legend, so a config reads like the keyboard.
    func code(for label: String) -> Int? {
        keys.first { $0.label?.lowercased() == label.lowercased() }?.code
    }

    /// The same keys, with the legends an input source types on them. Config keys follow the letter, so
    /// "z" stays on the key labeled Z, whichever key that is.
    func relabeled(_ labels: [Int: String]) -> Layout {
        var copy = self
        copy.placed = placed.map { placed in
            var placed = placed
            if let code = placed.key.code, let label = labels[code] { placed.key.label = label }
            return placed
        }
        return copy
    }

    /// Rows to places: each key starts where the one before it ended, plus its gap.
    static func place(_ rows: [[Key]]) -> [PlacedKey] {
        var placed: [PlacedKey] = []
        for (r, row) in rows.enumerated() {
            var x = 0.0
            for key in row {
                x += key.gap ?? 0
                if let stack = key.stack { // ↑ over ↓: each gets its share of the slot's height
                    for (i, part) in stack.enumerated() {
                        var part = part
                        part.width = key.width
                        part.height = 1 / Double(stack.count)
                        placed.append(PlacedKey(key: part, x: x, y: Double(r) + Double(i) / Double(stack.count)))
                    }
                } else {
                    placed.append(PlacedKey(key: key, x: x, y: Double(r)))
                }
                x += key.width ?? 1
            }
        }
        return placed
    }
}

/// Saved as `keys` with their places, whatever the file had: your own decks are free layouts.
extension Layout: Encodable {
    func encode(to encoder: Encoder) throws {
        enum Field: String, CodingKey { case name, type, author, keys }
        var c = encoder.container(keyedBy: Field.self)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encode(placed.map { placed in
            var key = placed.key
            key.x = placed.x
            key.y = placed.y
            key.gap = nil
            key.stack = nil
            return key
        }, forKey: .keys)
    }
}

extension Layout {
    /// The keys a deck is pressed with, in their keyboard rows: 1–0, Q–P, A–L, Z–/.
    static let triggerRows: [[(code: Int, label: String)]] = [
        [(kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"), (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"),
         (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"), (kVK_ANSI_0, "0"),
         (kVK_ANSI_Minus, "-"), (kVK_ANSI_Equal, "=")],
        [(kVK_ANSI_Q, "Q"), (kVK_ANSI_W, "W"), (kVK_ANSI_E, "E"), (kVK_ANSI_R, "R"), (kVK_ANSI_T, "T"),
         (kVK_ANSI_Y, "Y"), (kVK_ANSI_U, "U"), (kVK_ANSI_I, "I"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"),
         (kVK_ANSI_LeftBracket, "["), (kVK_ANSI_RightBracket, "]")],
        [(kVK_ANSI_A, "A"), (kVK_ANSI_S, "S"), (kVK_ANSI_D, "D"), (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"),
         (kVK_ANSI_H, "H"), (kVK_ANSI_J, "J"), (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_Semicolon, ";"),
         (kVK_ANSI_Quote, "'")],
        [(kVK_ANSI_Z, "Z"), (kVK_ANSI_X, "X"), (kVK_ANSI_C, "C"), (kVK_ANSI_V, "V"), (kVK_ANSI_B, "B"),
         (kVK_ANSI_N, "N"), (kVK_ANSI_M, "M"), (kVK_ANSI_Comma, ","), (kVK_ANSI_Period, "."), (kVK_ANSI_Slash, "/")],
    ]

    /// A blank grid. Its keys sit where they sit on the keyboard: a 3 × 3 grid is Q W E, A S D, Z X C,
    /// a fourth row starts at 1. Keys the rows run out of take the next free key.
    static func grid(name: String, columns: Int, rows: Int) -> Layout {
        let start = rows >= 4 ? 0 : 1
        var layout = Layout(name: name, rows: [])
        for r in 0..<rows {
            for c in 0..<columns {
                let row = start + r < triggerRows.count ? triggerRows[start + r] : []
                let trigger = c < row.count ? row[c] : nil
                layout.placed.append(PlacedKey(key: Key(label: trigger?.label, code: trigger?.code), x: Double(c), y: Double(r)))
            }
        }
        for i in layout.placed.indices where layout.placed[i].key.code == nil {
            layout.placed[i].key = layout.nextFreeKey() ?? Key()
        }
        return layout
    }

    /// The first key from 1–0, Q–P, A–L, Z–/ that no key of this deck uses yet.
    func nextFreeKey() -> Key? {
        let used = Set(placed.compactMap(\.key.code))
        return Self.triggerRows.joined().first { !used.contains($0.code) }.map { Key(label: $0.label, code: $0.code) }
    }

    /// Moved so the keys start at 0, 0.
    func normalized() -> Layout {
        let minX = placed.map { min($0.x, $0.extra.map { Double($0.minX) } ?? $0.x) }.min() ?? 0
        let minY = placed.map { min($0.y, $0.extra.map { Double($0.minY) } ?? $0.y) }.min() ?? 0
        var copy = self
        for i in copy.placed.indices {
            copy.placed[i].x -= minX
            copy.placed[i].y -= minY
        }
        return copy
    }
}

/// A key and where it sits. `extra` is a second rectangle of the same key, like the upper part of the L-shaped ISO Enter.
struct PlacedKey: Equatable {
    var key: Key
    var x: Double
    var y: Double
    var w: Double { key.width ?? 1 }
    var h: Double { key.height ?? 1 }
    var extra: CGRect? {
        key.w2.map { CGRect(x: x + (key.x2 ?? 0), y: y + (key.y2 ?? 0), width: $0, height: key.h2 ?? 1) }
    }
}

struct Key: Codable, Equatable {
    var label: String?
    var code: Int?        // macOS virtual key code; nil = nothing to trigger (Touch ID, layer keys)
    var width: Double?
    var height: Double?   // 2 for a tall key, 0.5 for the MacBook's ↑ and ↓
    var gap: Double?      // empty space before the key, in key units (split keyboards)
    var stack: [Key]?     // keys sharing one slot, top to bottom (↑ over ↓)
    var x: Double?        // a `keys` layout: where the key sits
    var y: Double?
    // A second rectangle, relative to the key, as keyboard-layout-editor.com describes the ISO Enter.
    var x2: Double?
    var y2: Double?
    var w2: Double?
    var h2: Double?

    /// Esc closes the deck; modifiers and caps lock never arrive as key presses.
    var isAssignable: Bool { code.map { !(53...63).contains($0) } ?? false }
}

/// How keys look: like Mac keycaps, like Stream Deck tiles, or glass. Each in light and dark.
enum Look: String, Codable, CaseIterable {
    case keycap, tile, glass
}

enum Appearance: String, Codable, CaseIterable {
    case system, dark, light
}

/// What a key shows as its picture.
enum KeyIcon: String, Codable, CaseIterable {
    case app, symbol, image  // app: the icon an extension shows, like Apps does for the app it opens
    case favicon             // the icon of the web page the key opens, downloaded to `image`
}

struct KeyAction: Codable, Equatable {
    /// What KeyCrate does itself. Everything else, opening apps, volume and emoji too, is an extension's action (`ext`).
    enum Kind: String, Codable, CaseIterable {
        case goToFolder // Finder's Go to Folder
        case shell, ext = "extension"
        case level   // target: the level's id; the deck shows that level's keys
        case back    // back to the main level
        case nextLevel, previousLevel // through Main and every level, and round again
    }
    var action: Kind
    var target: String?   // shell: zsh command · text · level: its id · extension: "<id>/<action>"
    var title: String?
    var settings: [String: String]?  // extension actions only, as the manifest declares them
    // How the key looks. Everything is optional: missing fields mean the defaults.
    var color: String?               // "#RRGGBB", the key's background
    var icon: KeyIcon?               // keys whose extension shows an icon (Apps) default to it, everything else to a symbol
    var symbol: String?              // SF Symbol name, instead of the default one
    var image: String?               // a picture file, for icon == .image
    var look: Look?                  // overrides the deck's look for this key
    var showLetter: Bool?
    var showTitle: Bool?

    var extensionRef: (id: String, action: String)? {
        guard action == .ext, let target, let slash = target.firstIndex(of: "/") else { return nil }
        return (String(target[..<slash]), String(target[target.index(after: slash)...]))
    }

    /// Who this key is to its extension, and what it showed last (Store.faces): keys with the same action and settings
    /// are one key. The settings go in as a hash, so their values (a token?) stay out of the id.
    var face: String? {
        guard action == .ext, let target else { return nil }
        guard let settings, !settings.isEmpty else { return target }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a: the same id in every run, should an extension keep state by it
        for byte in settings.sorted(by: { $0.key < $1.key }).flatMap({ Array("\($0.key)=\($0.value)\n".utf8) }) {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return target + "#" + String(hash, radix: 36)
    }

    /// Kinds from before they became the bundled extensions' actions (#73), for old configs and `keycrate set`.
    static func moved(_ kind: String, target: String?) -> KeyAction? {
        let given = target.flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case "open":
            let link = given?.contains("://") == true // anything with a scheme opens as a URL, see Actions.url(for:)
            return KeyAction(action: .ext, target: link ? "app.keycrate.links/open" : "app.keycrate.apps/open",
                             settings: given.map { [link ? "url" : "app": $0] })
        case "volumeUp": return KeyAction(action: .ext, target: "app.keycrate.audio/up")
        case "volumeDown": return KeyAction(action: .ext, target: "app.keycrate.audio/down")
        case "mute": return KeyAction(action: .ext, target: "app.keycrate.audio/mute")
        case "input": return KeyAction(action: .ext, target: "app.keycrate.keyboard-layout/switch", settings: given.map { ["layout": $0] })
        case "text", "emoji": return typing(given)
        default: return nil
        }
    }

    /// Type emoji for one emoji, Type text for anything else. One action typed both before #81.
    static func typing(_ text: String?) -> KeyAction {
        let emoji = text.map { $0.count == 1 && $0.first!.isEmoji } ?? false
        return KeyAction(action: .ext, target: emoji ? "app.keycrate.emoji/emoji" : "app.keycrate.emoji/type",
                         settings: text.map { [emoji ? "emoji" : "text": $0] })
    }
}

extension KeyAction {
    /// As written, and the kinds that moved to extensions (`moved`) as the extension actions they are now.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .action)
        action = .ext
        target = try c.decodeIfPresent(String.self, forKey: .target)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        settings = try c.decodeIfPresent([String: String].self, forKey: .settings)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        icon = try c.decodeIfPresent(KeyIcon.self, forKey: .icon)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        image = try c.decodeIfPresent(String.self, forKey: .image)
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        showLetter = try c.decodeIfPresent(Bool.self, forKey: .showLetter)
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle)
        if let known = Kind(rawValue: kind) {
            action = known
        } else if let moved = Self.moved(kind, target: target) {
            (target, settings) = (moved.target, moved.settings)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .action, in: c, debugDescription: "Unknown action \"\(kind)\"")
        }
        if target == "app.keycrate.emoji/type", let text = settings?["text"] { // an emoji key from before #81 is Type emoji now
            (target, settings) = (Self.typing(text).target, Self.typing(text).settings)
        }
    }
}

extension Character {
    /// Drawn as an emoji: 😂, ❤️ and 1️⃣, but not 1 or ©, which are emoji only with a variation selector.
    var isEmoji: Bool {
        unicodeScalars.contains { $0.properties.isEmojiPresentation } || (unicodeScalars.count > 1 && unicodeScalars.first?.properties.isEmoji == true)
    }
}

/// A folder with manifest.json and plugin.wasm, a WebAssembly module that KeyCrate runs while the deck is open.
/// Protocol: .claude/skills/keycrate-extension/SKILL.md.
struct Extension: Decodable, Equatable {
    struct Action: Decodable, Equatable {
        var id: String
        var name: String
        var symbol: String?
        var color: String?          // "#RRGGBB": its keys' color until the user picks one
        var repeats: Bool?          // holding Shift and the key presses it again and again, like volume
        var settings: [Setting]?
    }
    struct Setting: Decodable, Equatable {
        var key: String
        var title: String
        // none: a text field · "app": an app, file or folder, a path · "emoji": a text field with an Emoji… button
        // · "input": a keyboard layout's input source id (none = the next one) · "volume": a mounted volume, a path (none = the startup disk)
        var type: String?
        var placeholder: String?    // a text field's hint
    }
    var id: String
    var name: String
    var version: String
    var author: String?
    var description: String?
    var actions: [Action]
    var network: [String]?      // what it may reach through KeyCrate: "local" (your network), "api.example.com", "*.example.com"
    var folder: URL?            // where it was found, not part of the manifest
    var data: URL?              // its own folder, /data inside the module; not part of the manifest

    var module: URL? { folder?.appending(path: "plugin.wasm") }
    /// Inside KeyCrate.app, not installed later: only these may type into your apps.
    var bundled: Bool {
        folder?.deletingLastPathComponent().standardizedFileURL.path == Bundle.main.resourceURL?.appending(path: "Extensions").standardizedFileURL.path
    }
    func action(_ id: String) -> Action? { actions.first { $0.id == id } }

    static let localNetwork = "Local network"

    /// What it may reach, one name each, for Settings' Permissions: "Local network" for `local`, else the host.
    static func permissions(_ network: [String]?) -> [String] { (network ?? []).map { $0 == "local" ? localNetwork : $0 } }

    /// What it may reach, as a sentence for the command line; nil when it needs nothing.
    static func reach(_ network: [String]?) -> String? {
        guard let network, !network.isEmpty else { return nil }
        return network.map { $0 == "local" ? "your local network" : $0 }.formatted(.list(type: .and))
    }
}

/// What an extension says about one of its keys. Omitted fields keep their value.
struct ExtensionMessage: Decodable {
    var key: String
    var title: String?
    var symbol: String?
    var level: Double?
    var icon: String?           // the icon of this app, file or folder fills the key
    var open: String?           // ask KeyCrate to open an app, file or URL
    var type: String?           // ask KeyCrate to type this into the app in front; KeyCrate's own extensions only
}

/// What an extension showed on a key. A title of "" means none; a missing one, the action's name.
struct Live: Equatable {
    var title: String?
    var symbol: String?
    var level: Double?
    var icon: String?
}

struct Config: Codable, Equatable {
    var hotkey = "cmd+space"
    var keyboard = "macbook-pro-us"      // the default, shown when KeyCrate can't tell
    var keyboards: [String] = []         // the keyboards you own; the deck follows the one you type on
    var size = 54.0                      // key size in points
    var hideUnassigned = false
    var silent = false                   // one empty key instead of the keyboard, for keys you know by heart
    var look = Look.tile                 // every deck's look, unless the deck or a key says otherwise
    var appearance = Appearance.system
    var screen = ScreenChoice.mouse      // where decks show up
    var registry: String?                // marketplace index.json URL; none = Marketplace.registry
    var keys: [String: KeyAction] = [:]  // by legend, lowercased
    var decks: [String: DeckSettings] = [:]  // by layout id
    var shows: [String: String] = [:]    // keyboard you type on → the deck it shows; missing = its own
    var levels: [Level] = []             // more keys behind one key; `keys` is the main level

    func deck(_ id: String) -> DeckSettings { decks[id] ?? DeckSettings() }

    /// The deck a keyboard shows: its own, unless you picked another (the MacBook's everywhere, one grid for all).
    func deckShown(on keyboard: String) -> String { shows[keyboard] ?? keyboard }

    /// "cmd+opt+space" → Carbon key code and modifier mask.
    func parsedHotkey(in layout: Layout) -> (code: UInt32, modifiers: UInt32)? { Self.parse(hotkey, in: layout) }

    static func parse(_ hotkey: String, in layout: Layout) -> (code: UInt32, modifiers: UInt32)? {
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
    func actions(in layout: Layout, level id: String? = nil) -> [Int: KeyAction] {
        var byCode: [Int: KeyAction] = [:]
        let level = id.flatMap { id in levels.first { $0.id == id } }
        // Main's Next and Previous work on every level, so the same key goes all the way round. A level's own keys win.
        let around = keys.filter { $0.value.action == .nextLevel || $0.value.action == .previousLevel }
        // A level's own keys; keys it leaves empty fall through to the main level when it says so.
        let sources = level.map { [$0.fallThrough == true ? keys : around, $0.keys] } ?? [keys]
        for source in sources {
            for (label, action) in source {
                if let code = layout.code(for: label) { byCode[code] = action }
            }
        }
        return byCode
    }

    func level(_ id: String?) -> Level? { id.flatMap { id in levels.first { $0.id == id } } }

    /// The level `steps` after this one, with Main first and the last one leading back to it. nil is Main.
    func level(_ steps: Int, from id: String?) -> Level? {
        let count = levels.count + 1
        let here = levels.firstIndex { $0.id == id }.map { $0 + 1 } ?? 0
        let there = ((here + steps) % count + count) % count
        return there == 0 ? nil : levels[there - 1]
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
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? defaults.look
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? defaults.appearance
        registry = try c.decodeIfPresent(String.self, forKey: .registry)
        let keys = try c.decodeIfPresent([String: KeyAction].self, forKey: .keys) ?? [:]
        self.keys = Dictionary(keys.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        decks = try c.decodeIfPresent([String: DeckSettings].self, forKey: .decks) ?? [:]
        shows = try c.decodeIfPresent([String: String].self, forKey: .shows) ?? [:]
        screen = try c.decodeIfPresent(ScreenChoice.self, forKey: .screen) ?? defaults.screen
        levels = try c.decodeIfPresent([Level].self, forKey: .levels) ?? []
    }
}

/// More keys behind one key, like a Stream Deck folder or a Bazecor layer. A level key opens it,
/// Back returns, and its own shortcut can open the deck right on it.
struct Level: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var symbol: String?              // an emoji or an SF Symbol name, for its key and the deck's pill
    var hotkey: String?              // like "ctrl+cmd+space"
    var keys: [String: KeyAction] = [:]  // by legend, lowercased
    var fallThrough: Bool?           // keys without an action here use the main level's

    init(id: String, name: String, symbol: String? = nil, keys: [String: KeyAction] = [:]) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.keys = keys
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
        let keys = try c.decodeIfPresent([String: KeyAction].self, forKey: .keys) ?? [:]
        self.keys = Dictionary(keys.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        fallThrough = try c.decodeIfPresent(Bool.self, forKey: .fallThrough)
    }
}

enum ScreenChoice: String, Codable, CaseIterable {
    case mouse, main
}

/// Where a deck shows up: a spot on the screen, or next to the mouse pointer.
enum Spot: String, Codable, CaseIterable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight, mouse

    /// The deck's origin for a deck of `size` on a screen's visible frame. `slack` is the clear room around
    /// the plate (for its shadow), which may hang off the screen.
    func origin(for size: CGSize, in screen: CGRect, margin: CGFloat, mouse: CGPoint, slack: CGFloat = 0) -> CGPoint {
        let screen = screen.insetBy(dx: -slack, dy: -slack)
        let left = screen.minX + margin, right = screen.maxX - margin - size.width
        let bottom = screen.minY + margin, top = screen.maxY - margin - size.height
        let midX = screen.midX - size.width / 2, midY = screen.midY - size.height / 2
        let point: CGPoint = switch self {
        case .topLeft: CGPoint(x: left, y: top)
        case .top: CGPoint(x: midX, y: top)
        case .topRight: CGPoint(x: right, y: top)
        case .left: CGPoint(x: left, y: midY)
        case .center: CGPoint(x: midX, y: midY)
        case .right: CGPoint(x: right, y: midY)
        case .bottomLeft: CGPoint(x: left, y: bottom)
        case .bottom: CGPoint(x: midX, y: bottom)
        case .bottomRight: CGPoint(x: right, y: bottom)
        case .mouse: CGPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2)
        }
        // Never off screen, whatever the spot.
        return CGPoint(x: min(max(point.x, screen.minX), screen.maxX - size.width),
                       y: min(max(point.y, screen.minY), screen.maxY - size.height))
    }
}

/// What one deck changes from the defaults.
struct DeckSettings: Codable, Equatable {
    var look: Look?
    var appearance: Appearance?
    var hidden: [String] = []    // legends taken off the deck; the plate closes up around the rest
    var spot: Spot?              // where it shows up; missing = the middle of the screen
    var labels: String?          // the input source its keycaps follow; missing = automatic
    var margin: Double?          // distance from the screen's edge, in points

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance)
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        spot = try c.decodeIfPresent(Spot.self, forKey: .spot)
        labels = try c.decodeIfPresent(String.self, forKey: .labels)
        margin = try c.decodeIfPresent(Double.self, forKey: .margin)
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
    var faces: [String: Live] = [:]            // what extensions showed on their keys, by KeyAction.face; not saved
    var error: String?                         // config unreadable: shown, and saving stays off

    /// Where a shortcut's keys are looked up. They're keys of a real keyboard, which a deck of your own needn't have
    /// (a grid without Space): the default deck's layout, else the keyboards you own, else any.
    var shortcutLayout: Layout? {
        ([config.keyboard] + config.keyboards + layouts.keys.sorted()).lazy.compactMap { self.layouts[$0] }.first { $0.code(for: "space") != nil }
    }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/keycrate")
    static var configURL: URL { dir.appending(path: "config.json") }
    static var extensionsDir: URL { dir.appending(path: "extensions") }
    /// Each extension's own folder. Not in ~/.config, which people often publish with their dotfiles.
    static var dataDir: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/KeyCrate/Extensions") }
    static var layoutsDir: URL { dir.appending(path: "layouts") }

    /// Decks you made, saved in ~/.config/keycrate/layouts. The bundled ones don't change.
    func isOwn(_ id: String) -> Bool { FileManager.default.fileExists(atPath: Self.layoutsDir.appending(path: "\(id).json").path) }

    /// On disk first: an edit that can't be saved doesn't show either, and beeps.
    func saveLayout(_ layout: Layout, id: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(at: Self.layoutsDir, withIntermediateDirectories: true)
            try encoder.encode(layout).write(to: Self.layoutsDir.appending(path: "\(id).json"), options: .atomic)
            layouts[id] = layout
        } catch {
            log.error("layout not saved id=\(id, privacy: .public) reason=\("\(error)", privacy: .public)")
            NSSound.beep()
        }
    }

    /// A new deck of yours, named after `layout`, with an id no other deck has.
    func addDeck(_ layout: Layout) -> String {
        let slug = layout.name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        let base = slug.split(separator: "-").joined(separator: "-")
        var id = base.isEmpty ? "deck" : base
        var n = 2
        while layouts[id] != nil { id = "\(base)-\(n)"; n += 1 }
        saveLayout(layout, id: id)
        log.info("deck added id=\(id, privacy: .public) keys=\(layout.placed.count, privacy: .public)")
        return id
    }

    /// To the Trash, and out of the config: no keyboard shows it any more.
    func removeDeck(_ id: String) {
        try? FileManager.default.trashItem(at: Self.layoutsDir.appending(path: "\(id).json"), resultingItemURL: nil)
        layouts[id] = nil
        config.decks[id] = nil
        config.shows = config.shows.filter { $0.key != id && $0.value != id }
        config.keyboards.removeAll { $0 == id }
        if config.keyboard == id, let first = layouts.keys.sorted().first { config.keyboard = first }
        log.info("deck removed id=\(id, privacy: .public)")
    }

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
            let config = try Self.decode(Config.self, from: Self.configURL)
            let extensions = Self.loadExtensions()
            // Only what changed: each assignment redraws what shows it, Settings included.
            if config != self.config { self.config = config }
            if layouts != self.layouts { self.layouts = layouts }
            if extensions != self.extensions { self.extensions = extensions }
            if self.error != nil { self.error = nil }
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
                    guard FileManager.default.fileExists(atPath: folder.appending(path: "plugin.wasm").path) else {
                        throw ConfigError(description: "no plugin.wasm: extensions are WebAssembly now, native ones don't run anymore")
                    }
                    ext.folder = folder
                    ext.data = dataDir.appending(path: ext.id)
                    found[ext.id] = ext
                } catch {
                    log.error("extension skipped folder=\(folder.lastPathComponent, privacy: .public) reason=\("\(error)", privacy: .public)")
                }
            }
        }
        return found
    }

    @discardableResult func save() -> Bool {
        guard error == nil else { return false } // never overwrite a file we couldn't read
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(config).write(to: Self.configURL, options: .atomic)
            return true
        } catch {
            log.error(error)
            return false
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

/// What the deck panel shows right now.
@Observable final class Deck {
    var keyboard = ""                    // id of the layout on screen
    var layout = Layout(name: "", rows: [])
    var actions: [Int: KeyAction] = [:]
    var unit = 54.0
    var hideUnassigned = false
    var hidden: Set<String> = []         // legends taken off this deck
    var look = Look.tile
    var appearance = Appearance.system
    var silent = false
    var pressed: Int?                    // silent mode: the key the shelf shows
    var extensions: [String: Extension] = [:]
    var hotkey = ""
    var message: String?
    var level: Level?                    // the level on screen; nil = the main one
    var levels: [Level] = []

    /// Silent mode shows one slot instead of the keyboard, unless there is something to say.
    var showsShelf: Bool { silent && message == nil }
}
