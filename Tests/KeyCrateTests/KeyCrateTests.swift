import class AppKit.NSColor
import Carbon.HIToolbox
import CryptoKit
import Foundation
import class SwiftUI.NSHostingView
import struct SwiftUI.Color
import Testing
import WAT
@testable import KeyCrate

private let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources").standardized

@Test func bundledConfigWorksOnEveryBundledKeyboard() throws {
    let config = try Store.decode(Config.self, from: resources.appending(path: "config.json"))
    for id in Set(config.keyboards + [config.keyboard]) {
        let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/\(id).json"))
        #expect(layout.type != nil, "\(id) has no type, so it can't be detected")
        #expect(config.actions(in: layout).count == config.keys.count, "\(id) lacks a configured key")
        let hotkey = try #require(config.parsedHotkey(in: layout))
        #expect(hotkey.code == UInt32(kVK_Space) && hotkey.modifiers == UInt32(cmdKey))
    }
}

@Test func germanLegendsSitOnTheirPhysicalKeys() throws {
    let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json"))
    #expect(layout.code(for: "z") == kVK_ANSI_Y)
    #expect(layout.code(for: "ö") == kVK_ANSI_Semicolon)
}

@Test func deckFollowsTheKeyboardYouTypeOn() {
    var config = Config()
    config.keyboard = "macbook-pro-de"
    config.keyboards = ["macbook-pro-de", "dygma-raise"]
    let types = ["macbook-pro-de": "iso", "dygma-raise": "ansi", "macbook-pro-us": "ansi"]
    #expect(config.keyboard(typing: "ansi", types: types) == "dygma-raise")
    #expect(config.keyboard(typing: "iso", types: types) == "macbook-pro-de")
    #expect(config.keyboard(typing: nil, types: types) == "macbook-pro-de")
    #expect(config.keyboard(typing: "jis", types: types) == "macbook-pro-de")
}

@Test func partialConfigFallsBackToDefaults() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"keys": {"S": {"action": "shell", "target": "say hi"}}}"#.utf8))
    #expect(config.hotkey == "cmd+space")
    #expect(config.keys["s"]?.action == .shell)
}

@Test func keysFromBeforeExtensionsAreTheBundledExtensionsActions() throws {
    let json = #"{"keys": {"b": {"action": "open", "target": "/Applications/Safari.app", "title": "Web"}, "g": {"action": "open", "target": "https://github.com"}, "u": {"action": "volumeUp"}, "m": {"action": "mute"}, "s": {"action": "input", "target": "com.apple.keylayout.German"}, "x": {"action": "input"}, "t": {"action": "text", "target": "🎉"}}}"#
    let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    #expect(config.keys["b"] == KeyAction(action: .ext, target: "app.keycrate.apps/open", title: "Web", settings: ["app": "/Applications/Safari.app"]))
    #expect(config.keys["g"] == KeyAction(action: .ext, target: "app.keycrate.links/open", settings: ["url": "https://github.com"]))
    #expect(config.keys["u"]?.target == "app.keycrate.audio/up" && config.keys["m"]?.target == "app.keycrate.audio/mute")
    #expect(config.keys["s"]?.settings == ["layout": "com.apple.keylayout.German"] && config.keys["x"]?.settings == nil)
    #expect(config.keys["t"] == KeyAction(action: .ext, target: "app.keycrate.emoji/emoji", settings: ["emoji": "🎉"]))
    // Saved, they're written as what they are now.
    let saved = try JSONEncoder().encode(config.keys)
    #expect(try JSONDecoder().decode([String: KeyAction].self, from: saved) == config.keys)
    #expect(!String(decoding: saved, as: UTF8.self).contains("volumeUp"))
    // Each one is an action of a bundled extension, with the setting it fills.
    let bundled = try bundledExtensions()
    for kind in ["open", "volumeUp", "volumeDown", "mute", "input", "text"] {
        let action = try #require(KeyAction.moved(kind, target: kind == "open" ? "/Applications/Safari.app" : "x"))
        let ref = try #require(action.extensionRef)
        let settings = Set(bundled.first { $0.id == ref.id }?.action(ref.action)?.settings?.map(\.key) ?? [])
        #expect(bundled.first { $0.id == ref.id }?.action(ref.action) != nil && Set(action.settings?.keys ?? [:].keys).isSubset(of: settings), "\(kind)")
    }
}

@Test func keysWithTheSameActionAndSettingsAreOneKeyToTheirExtension() {
    let safari = KeyAction(action: .ext, target: "app.keycrate.apps/open", settings: ["app": "/Applications/Safari.app"])
    var looks = safari
    (looks.title, looks.color, looks.icon) = ("Web", "#C8352E", .symbol)
    #expect(safari.face == looks.face, "how a key looks doesn't change what its extension shows on it")
    #expect(safari.face != KeyAction(action: .ext, target: "app.keycrate.apps/open", settings: ["app": "/Applications/Mail.app"]).face)
    #expect(safari.face?.hasPrefix("app.keycrate.apps/open#") == true && safari.face?.contains("Safari") == false, "settings stay out of the id")
    #expect(KeyAction(action: .ext, target: "a.b/c", settings: ["x": "1", "y": "2"]).face == KeyAction(action: .ext, target: "a.b/c", settings: ["y": "2", "x": "1"]).face)
    #expect(KeyAction(action: .ext, target: "app.keycrate.audio/up").face == "app.keycrate.audio/up")
    #expect(KeyAction(action: .shell, target: "ls").face == nil)
}

@Test func volumeSnapsToSixteenSteps() {
    #expect(Volume.stepped(0.25, +1) == 0.3125)
    #expect(Volume.stepped(0.3, -1) == 0.25) // off-grid snaps first
    #expect(Volume.stepped(1, +1) == 1)
    #expect(Volume.stepped(0, -1) == 0)
}

@Test func inputCyclesThroughEnabledSources() {
    let ids = ["com.apple.keylayout.German", "com.apple.keylayout.US"]
    #expect(Input.next(after: ids[0], in: ids) == ids[1])
    #expect(Input.next(after: ids[1], in: ids) == ids[0])
    #expect(Input.next(after: "unknown", in: ids) == ids[0])
}

private func bundledExtensions() throws -> [Extension] {
    let folder = resources.appending(path: "../Extensions").standardized
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .map { $0.appending(path: "manifest.json") }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
        .map { try Store.decode(Extension.self, from: $0) }
}

@Test func bundledExtensionsPassTheChecksTheMarketplaceHasToo() throws {
    let bundled = try bundledExtensions()
    #expect(Set(bundled.map(\.id)).isSuperset(of: ["app.keycrate.apps", "app.keycrate.links", "app.keycrate.audio", "app.keycrate.keyboard-layout", "app.keycrate.system-stats"]))
    for ext in bundled { #expect(Check.manifestProblems(ext).isEmpty, "\(ext.id)") }
    let stats = try #require(bundled.first { $0.id == "app.keycrate.system-stats" })
    #expect(stats.action("storage")?.settings?.first?.type == "volume", "Settings shows a menu of volumes")
    #expect(bundled.first { $0.id == "app.keycrate.audio" }?.action("up")?.repeats == true, "held, volume goes on")
}

@Test func extensionActionsPointAtExtensionAndAction() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"keys": {"o": {"action": "extension", "target": "app.keycrate.system-stats/cpu"}}}"#.utf8))
    let ref = try #require(config.keys["o"]?.extensionRef)
    #expect(ref.id == "app.keycrate.system-stats" && ref.action == "cpu")
    #expect(KeyAction(action: .shell, target: "a/b").extensionRef == nil)
}

@Test func extensionMessagesKeepOmittedFields() throws {
    let message = try JSONDecoder().decode(ExtensionMessage.self, from: Data(#"{"key": "o", "level": 0.5}"#.utf8))
    #expect(message.key == "o" && message.level == 0.5 && message.title == nil)
}

@Test func extensionsReachOnlyTheHostsTheirManifestLists() {
    let hue = ["local", "discovery.meethue.com"]
    #expect(HTTP.allows(URL(string: "http://192.168.1.20/api/x/lights")!, hue))
    #expect(HTTP.allows(URL(string: "http://10.0.0.4/")!, hue) && HTTP.allows(URL(string: "http://hue-bridge.local/")!, hue))
    #expect(HTTP.allows(URL(string: "https://discovery.meethue.com/")!, hue))
    #expect(!HTTP.allows(URL(string: "https://evil.example/?k=1")!, hue))
    #expect(!HTTP.allows(URL(string: "http://127.0.0.1:8080/")!, hue), "this Mac itself isn't its local network")
    #expect(!HTTP.allows(URL(string: "http://192.168.1.20.nip.io/")!, hue), "a name that looks like an address")
    #expect(!HTTP.allows(URL(string: "file:///etc/passwd")!, hue))
    #expect(HTTP.allows(URL(string: "https://api.github.com/")!, ["*.github.com"]))
    #expect(!HTTP.allows(URL(string: "https://notgithub.com/")!, ["*.github.com"]))
}

/// A WebAssembly extension that writes back what it reads, or, with `spin`, never reads at all.
/// An extension that writes back what it reads: it "sends" whatever line `events` gives it.
@MainActor private func runEcho(spin: Bool = false, events: [[String: Any]] = [["event": "appear", "key": "a", "action": "echo", "settings": [:]]])
    async throws -> (messages: [ExtensionMessage], trace: [String]) {
    let echo = """
        (module
          (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
          (import "wasi_snapshot_preview1" "fd_write" (func $write (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (func (export "_start")
            \(spin ? "(loop $spin (br $spin))" : "")
            (loop $again
              (i32.store (i32.const 0) (i32.const 16))
              (i32.store (i32.const 4) (i32.const 1024))
              (if (call $read (i32.const 0) (i32.const 0) (i32.const 1) (i32.const 8)) (then (return)))
              (if (i32.eqz (i32.load (i32.const 8))) (then (return)))
              (i32.store (i32.const 4) (i32.load (i32.const 8)))
              (drop (call $write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 12)))
              (br $again))))
        """
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(try wat2wasm(echo)).write(to: folder.appending(path: "plugin.wasm"))
    let ext = Extension(id: "com.example.echo", name: "Echo", version: "1", actions: [], folder: folder)
    let host = ExtensionHost()
    var messages: [ExtensionMessage] = [], trace: [String] = []
    host.onMessage = { messages.append($1) }
    host.trace = { trace.append($0) }
    for event in events { // one at a time: each comes back before the next goes in
        let back = trace.count { $0.hasPrefix("<- ") }
        host.send(ext, event)
        for _ in 0..<50 where !spin && trace.count(where: { $0.hasPrefix("<- ") }) == back { try await Task.sleep(for: .milliseconds(20)) }
    }
    host.stopAll()
    for _ in 0..<250 where !trace.contains("-- exited") { try await Task.sleep(for: .milliseconds(20)) }
    return (messages, trace)
}

@MainActor @Test func extensionsRunAsWebAssemblyUntilStdinCloses() async throws {
    let (messages, trace) = try await runEcho()
    #expect(messages.first?.key == "a", "the line it wrote came back as a key update")
    #expect(trace.contains("-> EOF") && trace.last == "-- exited", "\(trace)")
}

@MainActor @Test func extensionsChangeThingsOnlyAfterAPress() async throws {
    // Without a press, KeyCrate drops an "open" and refuses to change the volume; after one, the "open" goes through.
    // Typing is for KeyCrate's own extensions, press or not.
    let (messages, trace) = try await runEcho(events: [
        ["key": "a", "open": "https://example.com/1"],
        ["id": "1", "request": "audio", "muted": "toggle"],
        ["event": "press", "key": "a", "action": "echo", "settings": [:]],
        ["key": "a", "open": "https://example.com/2"],
        ["key": "a", "type": "hi"],
    ])
    #expect(messages.compactMap(\.open) == ["https://example.com/2"], "\(trace)")
    #expect(messages.allSatisfy { $0.type == nil } && trace.contains { $0.contains("\"type\" is for KeyCrate's own extensions") }, "\(trace)")
    #expect(trace.contains { $0.contains("audio changed without a press") } && trace.contains { $0.contains("Only a press") }, "\(trace)")
}

@MainActor @Test func anExtensionThatNeverEndsIsStopped() async throws {
    let (_, trace) = try await runEcho(spin: true)
    #expect(trace.contains("!! still running 2 s after EOF: stopped"), "\(trace)")
    #expect(trace.last == "-- exited", "it stopped after EOF, in its loop")
}

@Test func installsOnlyAVerifiedPackage() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let package = root.appending(path: "package/demo")
    try fm.createDirectory(at: package, withIntermediateDirectories: true)
    try Data(#"{"id":"com.example.demo","name":"Demo","version":"1.0.0","actions":[]}"#.utf8)
        .write(to: package.appending(path: "manifest.json"))
    try Data("\0asm".utf8).write(to: package.appending(path: "plugin.wasm"))
    let zip = root.appending(path: "demo.zip")
    let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", "--keepParent", package.path, zip.path])
    ditto.waitUntilExit()
    let sha = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
    let extensions = root.appending(path: "extensions")

    var tampered = Listing(id: "com.example.demo", name: "Demo", version: "1.0.0", download: zip, sha256: String(repeating: "0", count: 64))
    await #expect(throws: (any Error).self) { try await Marketplace.install(tampered, into: extensions) }
    #expect(!fm.fileExists(atPath: extensions.appending(path: "com.example.demo").path))

    tampered.sha256 = sha
    try await Marketplace.install(tampered, into: extensions)
    #expect(fm.fileExists(atPath: extensions.appending(path: "com.example.demo/manifest.json").path))
}

@Test func plateIsOneShapeWithFlatEdgesAndHoles() {
    let key = { (x: CGFloat, y: CGFloat) in CGRect(x: x * 70, y: y * 70, width: 80, height: 80) } // 10 pt overlap, like the plate's padding
    // Two keys side by side: one outline with four corners, so the top edge stays flat where they meet.
    #expect(Outline.loops([key(0, 0), key(1, 0)]).map(\.count) == [4])
    // 3×3 with the middle key taken out: the outline plus a hole.
    let ring = (0..<3).flatMap { y in (0..<3).map { x in key(CGFloat(x), CGFloat(y)) } }.enumerated().filter { $0.offset != 4 }.map(\.element)
    #expect(Outline.loops(ring).map(\.count).sorted() == [4, 4])
    // An L: six corners.
    #expect(Outline.loops([key(0, 0), key(0, 1), key(1, 1)]).map(\.count) == [6])
    #expect(Outline.loops([]).isEmpty)
}

@Test func germanEnterIsOneLShapedKeyAndArrowsStack() throws {
    let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json"))
    let enter = try #require(layout.placed.first { $0.key.code == kVK_Return })
    #expect(enter.h == 2 && enter.w == 0.75)
    #expect(enter.extra == CGRect(x: enter.x - 0.25, y: enter.y, width: 1, height: 1)) // the wider upper part
    #expect(layout.placed.filter { $0.key.label == nil && $0.key.code == nil }.count == 1, "only the Touch ID key has no code")
    let up = try #require(layout.placed.first { $0.key.code == kVK_UpArrow })
    let down = try #require(layout.placed.first { $0.key.code == kVK_DownArrow })
    #expect(up.h == 0.5 && down.h == 0.5 && down.y == up.y + 0.5 && down.x == up.x)
}

@Test func freeLayoutsPlaceKeysAnywhere() throws {
    let json = #"{"name": "Numpad", "keys": [{"label": "0", "code": 82, "x": 0, "y": 4, "width": 2}, {"label": "⏎", "code": 76, "x": 3, "y": 3, "height": 2}]}"#
    let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
    #expect(layout.placed.map(\.x) == [0, 3] && layout.placed.map(\.w) == [2, 1] && layout.placed.map(\.h) == [1, 2])
    #expect(layout.code(for: "0") == 82)
}

@Test func keysLookFromTheirActionKindUntilYouPickAColor() throws {
    #expect(KeyStyle.defaultColor(KeyAction(action: .shell)) == "#2C2C2E")
    #expect(KeyStyle.isLight("#F5C400") && KeyStyle.isLight("#F2F2F7") && !KeyStyle.isLight("#1E7F3B"))
    let config = try JSONDecoder().decode(Config.self, from: Data(##"{"look": "glass", "decks": {"dygma-raise": {"look": "keycap", "hidden": ["Q"]}}, "keys": {"c": {"action": "open", "target": "/System/Applications/Calendar.app", "color": "#F2F2F7", "icon": "symbol"}}}"##.utf8))
    #expect(config.look == .glass && config.deck("dygma-raise").look == .keycap && config.deck("dygma-raise").hidden == ["Q"])
    #expect(config.deck("macbook-pro-de").look == nil, "a deck without settings uses the defaults")
    #expect(config.keys["c"]?.icon == .symbol && config.keys["c"]?.color == "#F2F2F7")
}

@Test func decksShowUpOnTheirSpotAndStayOnScreen() {
    let screen = CGRect(x: 0, y: 80, width: 1500, height: 900), size = CGSize(width: 400, height: 300)
    // Top left, 16 pt from the edges, counted from the plate: the panel's 20 pt of shadow room hang off the screen.
    #expect(Spot.topLeft.origin(for: size, in: screen, margin: 16, mouse: .zero, slack: 20) == CGPoint(x: -4, y: 80 + 900 - 16 - 300 + 20))
    #expect(Spot.center.origin(for: size, in: screen, margin: 16, mouse: .zero) == CGPoint(x: 550, y: 380))
    // Next to a mouse in the corner: pulled back on screen.
    #expect(Spot.mouse.origin(for: size, in: screen, margin: 16, mouse: CGPoint(x: 1490, y: 90)) == CGPoint(x: 1100, y: 80))
}

@Test func keyboardsShowTheirOwnDeckUnlessYouPickAnother() throws {
    var config = Config()
    #expect(config.deckShown(on: "dygma-raise") == "dygma-raise")
    config.shows["dygma-raise"] = "macbook-pro-de"
    #expect(config.deckShown(on: "dygma-raise") == "macbook-pro-de")
    #expect(HotkeyRecorder.display("cmd+space") == "⌘ Space" && HotkeyRecorder.display("ctrl+opt+k") == "⌃⌥ K")
}

@Test func shortcutsAreReadOnAKeyboardWithASpaceKey() throws {
    let store = Store()
    store.layouts = ["grid": Layout(name: "My Grid", rows: [[Key(label: "Q", code: kVK_ANSI_Q)]]),
                     "macbook-pro-de": try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json"))]
    store.config.keyboard = "grid" // a deck of your own, without Space, is the default one
    let hotkey = try #require(store.shortcutLayout.flatMap { store.config.parsedHotkey(in: $0) })
    #expect(hotkey.code == UInt32(kVK_Space) && hotkey.modifiers == UInt32(cmdKey))
}

@Test func glyphsOnDarkGlassArePastels() throws {
    func hsb(_ color: Color) throws -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        let c = try #require(NSColor(color).usingColorSpace(.sRGB))
        return (c.hueComponent, c.saturationComponent, c.brightnessComponent)
    }
    for (hex, hue) in [("#1E7F3B", 0.383), ("#B44D00", 0.071), ("#7B3FC4", 0.742), ("#005BB5", 0.583)] {
        let pastel = try hsb(KeyStyle.lighter(hex))
        #expect(abs(pastel.h - hue) < 0.02 && pastel.s <= 0.46 && pastel.b > 0.98, "\(hex): \(pastel)")
    }
    let grey = try hsb(KeyStyle.lighter("#3A3A3C"))
    #expect(grey.s < 0.02 && grey.b > 0.85, "greys go nearly white: \(grey)")
}

@Test func whatWasOpenedLastComesToTheFront() {
    let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    #expect(Actions.app(for: finder.path) == finder, "an app is itself")
    #expect(Actions.app(for: "/Applications")?.lastPathComponent == "Finder.app", "a folder is the Finder's")
    #expect(Actions.app(for: "https://example.com")?.pathExtension == "app", "a web page is the browser's")
    #expect(Actions.app(for: "raycast://confetti") == nil, "other links bring up what they need themselves")
}

@MainActor @Test func theSizePreviewsKeysAreAsBigAsTheRealDecks() throws {
    for id in ["macbook-pro-us", "macbook-pro-de", "dygma-raise"] {
        let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/\(id).json"))
        // The size the preview reckons with is the size the deck takes on screen, at any key size.
        for unit in [32.0, 54, 71.5, 96] {
            let view = NSHostingView(rootView: DeckView(layout: layout, actions: [:], unit: unit)).fittingSize
            let size = DeckMetrics(unit: unit).size(of: layout.placed)
            #expect(abs(view.width - size.width) < 1 && abs(view.height - size.height) < 1, "\(id) at \(unit): \(view) on screen, \(size) reckoned")
        }
        // Big keys shrink on a laptop screen until the deck fits it; small ones stay as they are.
        let laptop = CGSize(width: 1512, height: 944)
        let unit = DeckMetrics.unit(96, for: layout.placed, on: laptop)
        let size = DeckMetrics(unit: unit).size(of: layout.placed)
        #expect(unit < 96 && size.width < laptop.width && size.height < laptop.height, "\(id): \(unit)")
        #expect(DeckMetrics.unit(40, for: layout.placed, on: laptop) == 40)
    }
    #expect(DeckMetrics.unit(96, for: [], on: CGSize(width: 1512, height: 944)) == 96, "no keys to show: nothing to fit")
}

@Test func anActionLandsOnTheKeyUnderThePointer() throws {
    let m = DeckMetrics(unit: 54)
    let middle = { (r: CGRect) in CGPoint(x: r.midX, y: r.midY) }
    for id in ["macbook-pro-us", "macbook-pro-de", "dygma-raise"] {
        let keys = try Store.decode(Layout.self, from: resources.appending(path: "layouts/\(id).json")).placed
        for i in keys.indices {
            #expect(m.key(at: middle(m.frame(keys[i])), of: keys) == i, "\(id): \(keys[i].key.label ?? "no legend")")
        }
    }
    let german = try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json")).placed
    let enter = try #require(german.firstIndex { $0.key.code == kVK_Return })
    let upper = m.frame(try #require(german[enter].extra))
    #expect(m.key(at: CGPoint(x: upper.minX + 2, y: upper.midY), of: german) == enter, "the L's upper part sticks out to the left")
    // Between Q and W, the nearer one takes it. Off the deck, none does.
    let q = try #require(german.firstIndex { $0.key.code == kVK_ANSI_Q }), right = m.frame(german[q]).maxX
    #expect(m.key(at: CGPoint(x: right + 2, y: m.frame(german[q]).midY), of: german) == q)
    #expect(m.key(at: CGPoint(x: right + m.gap - 2, y: m.frame(german[q]).midY), of: german) == q + 1)
    #expect(m.key(at: .zero, of: german) == nil)
}

@Test func levelsHideMoreKeysBehindOneKey() throws {
    // The config KeyCrate starts with: its second level is set up as emojis, and D opens it.
    let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/dygma-raise.json"))
    var config = try Store.decode(Config.self, from: resources.appending(path: "config.json"))
    let second = try #require(config.levels.first)
    let laughing = KeyAction(action: .ext, target: "app.keycrate.emoji/emoji", settings: ["emoji": "😂"])
    #expect(second.id == "level-2" && second.keys.values.filter { $0.target == laughing.target }.count == 20 && second.keys["d"]?.action == .back)
    #expect(config.actions(in: layout)[kVK_ANSI_D] == KeyAction(action: .level, target: second.id))
    #expect(config.actions(in: layout, level: second.id)[kVK_ANSI_Q] == laughing)
    // A level's own keys, and the main level's where it says so.
    #expect(config.actions(in: layout, level: second.id)[kVK_ANSI_C] == nil, "C opens Calendar on main, nothing on the second level")
    config.levels[0].fallThrough = true
    #expect(config.actions(in: layout, level: second.id)[kVK_ANSI_C]?.target == "app.keycrate.apps/open")
    // Next and Previous go through Main and every level, and round again.
    config.levels[0].fallThrough = nil
    config.levels.append(Level(id: "level-3", name: "Three"))
    #expect([nil, "level-2", "level-3"].map { config.level(1, from: $0)?.id } == ["level-2", "level-3", nil])
    #expect([nil, "level-2", "level-3"].map { config.level(-1, from: $0)?.id } == ["level-3", nil, "level-2"])
    #expect(Config().level(1, from: nil) == nil && Config().level(-1, from: nil) == nil, "only Main: stays there")
    // On Main, they work on every level, unless the level uses the key itself.
    config.keys["v"] = KeyAction(action: .nextLevel)
    config.keys["q"] = KeyAction(action: .previousLevel)
    #expect(config.actions(in: layout, level: "level-3") == [kVK_ANSI_V: KeyAction(action: .nextLevel), kVK_ANSI_Q: KeyAction(action: .previousLevel)])
    #expect(config.actions(in: layout, level: "level-2")[kVK_ANSI_Q] == laughing)
    // Nothing adds levels to a config that has none.
    let bare = try JSONDecoder().decode(Config.self, from: Data(#"{"keys": {"c": {"action": "mute"}}}"#.utf8))
    #expect(bare.levels.isEmpty && bare.keys["d"] == nil)
}

@MainActor @Test func keycapsFollowTheInputSourceAndConfigKeysFollowTheLetter() throws {
    let layout = try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json"))
    let us = KeyLabels.labels(inputSourceID: "com.apple.keylayout.US", keyboard: .iso)
    try #require(!us.isEmpty, "the U.S. layout is always installed")
    let relabeled = layout.relabeled(us)
    // The German file says Z on code 16; with U.S. labels that key is Y, and "z" moves to code 6.
    #expect(relabeled.code(for: "y") == kVK_ANSI_Y && relabeled.code(for: "z") == kVK_ANSI_Z)
    #expect(relabeled.code(for: "esc") == kVK_Escape, "glyph keys keep the layout's own legend")
    var settings = DeckSettings()
    settings.labels = "com.apple.keylayout.US"
    #expect(DeckLabels.layout(layout, settings: settings).code(for: "z") == kVK_ANSI_Z)
}

@Test func gridsSitWhereTheirKeysAreAndDecksSaveAsFreeLayouts() throws {
    let codes = { (layout: Layout) in layout.placed.map { $0.key.code } }
    // 3 × 3 is Q W E, A S D, Z X C; a fourth row starts at the number row.
    #expect(codes(Layout.grid(name: "3", columns: 3, rows: 3)) == [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C])
    #expect(codes(Layout.grid(name: "4", columns: 1, rows: 4)) == [kVK_ANSI_1, kVK_ANSI_Q, kVK_ANSI_A, kVK_ANSI_Z])
    // 9 × 6: rows past Z take the free keys left, each key once.
    let big = Layout.grid(name: "9x6", columns: 9, rows: 6)
    #expect(big.placed.count == 54 && Set(big.placed.compactMap(\.key.code)).count == big.placed.compactMap(\.key.code).count)
    #expect(big.placed.compactMap(\.key.code).count == 45, "1–=, Q–], A–', Z–/: 45 keys, the rest wait for one")
    // Saved as `keys` with places; the German Enter and the half-height arrows come back the same.
    let mac = try Store.decode(Layout.self, from: resources.appending(path: "layouts/macbook-pro-de.json"))
    let again = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(mac))
    let frames = { (layout: Layout) in layout.placed.map { [$0.x, $0.y, $0.w, $0.h] + ($0.extra.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []) } }
    #expect(frames(again) == frames(mac))
    // Moved so the keys start at 0, 0.
    var moved = Layout.grid(name: "2", columns: 2, rows: 1)
    moved.placed[0].x = -1.5
    #expect(moved.normalized().placed.map(\.x) == [0, 2.5])
    #expect(moved.nextFreeKey()?.code == kVK_ANSI_1)
}

@Test func aFreshInstallShowsTheMacBookDeckOfYourKeyboardsShape() throws {
    let config = try Store.decode(Config.self, from: resources.appending(path: "config.json"))
    let types = ["dygma-raise": "ansi", "macbook-pro-us": "ansi", "macbook-pro-de": "iso"]
    #expect(config.keyboard(typing: "ansi", types: types) == "macbook-pro-us", "not the Raise: most ANSI keyboards aren't one")
    #expect(config.keyboard(typing: "iso", types: types) == "macbook-pro-de")
    #expect(config.keyboard(typing: "jis", types: types) == "macbook-pro-us")
}

@Test func keyboardLayoutEditorFilesBecomeDecks() throws {
    let json = #"""
    [{"name": "Tiny ISO"},
     ["Esc", {"x": 1}, "F1"],
     ["~\n`", "!\n1", "@\n2"],
     [{"w": 1.5}, "Tab", "Q", "W", {"x": 0.25, "w": 1.25, "h": 2, "w2": 1.5, "h2": 1, "x2": -0.25}, "Enter"],
     [{"w": 2.25}, "Shift", "Brush", {"w": 2.75}, "Shift"],
     [{"w": 6.25}, ""]]
    """#
    let layout = try KLE.layout(Data(json.utf8), name: "file", labels: [:])
    #expect(layout.name == "Tiny ISO")
    let keys = layout.placed.map { ($0.key.code, $0.x, $0.y, $0.w, $0.h) }
    #expect(keys[1].0 == kVK_F1 && keys[1].1 == 2, "x moves the next key")
    #expect(layout.placed.count == 13 && keys[3].0 == kVK_ANSI_1, "the key's own legend is the lower one")
    let enter = layout.placed[8]
    #expect(enter.key.code == kVK_Return && enter.x == 3.75 && enter.h == 2 && enter.extra == CGRect(x: 3.5, y: 2, width: 1.5, height: 1))
    #expect(layout.placed[10].key.code == kVK_ANSI_3, "a legend no key types gets the next free key")
    #expect(layout.placed[11].key.code == kVK_RightShift && layout.placed[11].w == 2.75)
    #expect(layout.placed[12].key.code == kVK_Space && layout.placed[12].y == 4)
    #expect(throws: ConfigError.self) { try KLE.layout(Data("{}".utf8), name: "x", labels: [:]) }
}

@Test func typeEmojiOrTextBecomesOneOfTwo() throws {
    // One action typed both before #81: a single emoji is Type emoji now, anything else Type text.
    let json = #"{"keys": {"a": {"action": "extension", "target": "app.keycrate.emoji/type", "settings": {"text": "❤️"}}, "b": {"action": "extension", "target": "app.keycrate.emoji/type", "settings": {"text": "Grüße"}}, "c": {"action": "text", "target": "1"}}}"#
    let keys = try JSONDecoder().decode(Config.self, from: Data(json.utf8)).keys
    #expect(keys["a"] == KeyAction(action: .ext, target: "app.keycrate.emoji/emoji", settings: ["emoji": "❤️"]))
    #expect(keys["b"] == KeyAction(action: .ext, target: "app.keycrate.emoji/type", settings: ["text": "Grüße"]))
    #expect(keys["c"]?.target == "app.keycrate.emoji/type", "a digit is text, not an emoji")
}

@Test func faviconsBiggestFirst() {
    let html = #"<head><link rel="icon" href="/favicon-32.png" sizes="32x32"><link rel='apple-touch-icon' href="https://cdn.example.com/touch.png"><link rel="stylesheet" href="/site.css"></head>"#
    #expect(Favicon.links(in: html, base: URL(string: "https://example.com/docs/page")!).map(\.absoluteString)
            == ["https://cdn.example.com/touch.png", "https://example.com/favicon-32.png"])
}

@Test func draggedKeysLandOnQuarterKeys() {
    #expect(DeckView.snapped(1.3) == 1.25)
    #expect(DeckView.snapped(-0.1).sign == .plus, "dragged to the edge: 0, not -0")
}
