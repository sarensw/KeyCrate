import Carbon.HIToolbox
import CryptoKit
import Foundation
import Testing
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
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"keys": {"S": {"action": "mute"}}}"#.utf8))
    #expect(config.hotkey == "cmd+space")
    #expect(config.keys["s"]?.action == .mute)
}

@Test func volumeSnapsToSixteenSteps() {
    #expect(Volume.stepped(0.25, +1) == 0.3125)
    #expect(Volume.stepped(0.3, -1) == 0.25) // off-grid snaps first
    #expect(Volume.stepped(1, +1) == 1)
    #expect(Volume.stepped(0, -1) == 0)
}

@Test func volumeKeysFormOneSlider() {
    let h: CGFloat = 54, gap: CGFloat = 6, r: CGFloat = 7
    let level = { (v: Float, upper: Bool) in KeyCap.sliderLevel(v, upper: upper, height: h, gap: gap, radius: r) }
    #expect(level(0, false) == r)                // bubble resting on the bottom of the down key
    #expect(level(1, true) == h - r)             // and on the top of the up key at 100%
    #expect(level(0.5, false) == h + gap / 2)    // at 50% it straddles the seam:
    #expect(level(0.5, true) == -gap / 2)        // half on each key
    // Silent mode's shelf shows one volume key: a plain meter.
    #expect(KeyCap.sliderLevel(0, upper: true, solo: true, height: h, gap: gap, radius: r) == 0)
    #expect(KeyCap.sliderLevel(0.5, upper: true, solo: true, height: h, gap: gap, radius: r) == h / 2)
}

@Test func inputCyclesThroughEnabledSources() {
    let ids = ["com.apple.keylayout.German", "com.apple.keylayout.US"]
    #expect(Input.next(after: ids[0], in: ids) == ids[1])
    #expect(Input.next(after: ids[1], in: ids) == ids[0])
    #expect(Input.next(after: "unknown", in: ids) == ids[0])
}

@Test func bundledExtensionManifestDecodes() throws {
    let url = resources.appending(path: "../Extensions/system-stats/manifest.json").standardized
    let ext = try Store.decode(Extension.self, from: url)
    #expect(ext.id == "app.keycrate.system-stats")
    #expect(ext.action("cpu")?.symbol == "cpu")
}

@Test func extensionActionsPointAtExtensionAndAction() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"keys": {"o": {"action": "extension", "target": "app.keycrate.system-stats/cpu"}}}"#.utf8))
    let ref = try #require(config.keys["o"]?.extensionRef)
    #expect(ref.id == "app.keycrate.system-stats" && ref.action == "cpu")
    #expect(KeyAction(action: .open, target: "a/b").extensionRef == nil)
}

@Test func extensionMessagesKeepOmittedFields() throws {
    let message = try JSONDecoder().decode(ExtensionMessage.self, from: Data(#"{"key": "o", "level": 0.5}"#.utf8))
    #expect(message.key == "o" && message.level == 0.5 && message.title == nil)
}

@Test func installsOnlyAVerifiedPackage() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let package = root.appending(path: "package/demo")
    try fm.createDirectory(at: package, withIntermediateDirectories: true)
    try Data(#"{"id":"com.example.demo","name":"Demo","version":"1.0.0","executable":"demo","actions":[]}"#.utf8)
        .write(to: package.appending(path: "manifest.json"))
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
