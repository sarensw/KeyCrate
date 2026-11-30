import AppKit
import ApplicationServices
import AudioToolbox
import Carbon
import CoreAudio
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "actions")

enum Actions {
    /// `inBackground`: Shift holds the deck open for more keys, so what opens must not take the keyboard.
    static func run(_ action: KeyAction, inBackground: Bool = false) {
        log.info("run action=\(action.action.rawValue, privacy: .public)")
        switch action.action {
        case .open: open(action.target, inBackground: inBackground)
        case .goToFolder: GoToFolder.open()
        case .volumeUp: Volume.step(+1)
        case .volumeDown: Volume.step(-1)
        case .mute: Volume.muted.toggle()
        case .input: Input.select(action.target)
        case .shell: shell(action.target)
        case .ext: break // the extension host delivers the press
        case .level, .back, .nextLevel, .previousLevel, .text: break // the deck handles these: they change what it shows, or type into your app
        }
    }

    /// App bundles, files and folders by path; anything with a scheme (raycast://, https://) as a URL.
    static func url(for target: String) -> URL? {
        target.contains("://") ? URL(string: target) : URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
    }

    static func open(_ target: String?, inBackground: Bool = false) {
        guard inBackground else {
            if let target, let url = url(for: target), NSWorkspace.shared.open(url) { return }
            return log.error("open failed target=\(target ?? "nil", privacy: .public)")
        }
        guard let target, let url = url(for: target) else { return }
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        let done = { (_: NSRunningApplication?, error: Error?) in
            if let error { log.error("open failed target=\(target, privacy: .public) reason=\("\(error)", privacy: .public)") }
        }
        if isApp(url) {
            NSWorkspace.shared.openApplication(at: url, configuration: quietly, completionHandler: done)
        } else {
            NSWorkspace.shared.open(url, configuration: quietly, completionHandler: done)
        }
    }

    private static func isApp(_ url: URL) -> Bool { url.isFileURL && url.pathExtension == "app" }

    /// The app behind a target: itself, or the one that opens this file, folder or web page.
    /// Other links (raycast://…) bring up what they need on their own.
    static func app(for target: String) -> URL? {
        guard let url = url(for: target) else { return nil }
        if isApp(url) { return url }
        return url.isFileURL || ["http", "https"].contains(url.scheme) ? NSWorkspace.shared.urlForApplication(toOpen: url) : nil
    }

    private static func shell(_ command: String?) {
        guard let command else { return }
        do {
            // -l so Homebrew & co. are on PATH; GUI apps start with a bare one.
            try Process.run(URL(fileURLWithPath: "/bin/zsh"), arguments: ["-lc", command])
        } catch {
            log.error(error)
        }
    }
}

/// System output volume through CoreAudio: no permission prompt, unlike synthesizing media keys.
enum Volume {
    static var level: Float {
        get { get(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(0)) }
        set { set(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(min(1, max(0, newValue)))) }
    }

    static var muted: Bool {
        get { get(kAudioDevicePropertyMute, UInt32(0)) != 0 }
        set { set(kAudioDevicePropertyMute, UInt32(newValue ? 1 : 0)) }
    }

    static func step(_ direction: Float) {
        if direction > 0, muted { muted = false }
        level = stepped(level, direction)
    }

    /// The hardware volume keys move in 16 steps; snap to the same grid.
    static func stepped(_ volume: Float, _ direction: Float) -> Float {
        min(1, max(0, ((volume * 16).rounded() + direction) / 16))
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    // ponytail: re-reads the default device on every call, so switching to AirPods just works. Cache + listener if it ever shows up in a profile.
    private static var device: AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private static func get<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ initial: T) -> T {
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        var addr = address(selector)
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value)
        if status != noErr { log.error("audio get failed selector=\(selector, privacy: .public) status=\(status, privacy: .public)") }
        return value
    }

    private static func set<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ value: T) {
        var value = value
        var addr = address(selector)
        let status = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value)
        if status != noErr { log.error("audio set failed selector=\(selector, privacy: .public) status=\(status, privacy: .public)") }
    }
}

/// Keyboard layouts / input sources via Text Input Sources (Carbon, still the only API for it).
enum Input {
    static var currentName: String { property(current, kTISPropertyLocalizedName) }

    /// The layouts enabled in System Settings, for the Settings picker.
    static func enabled() -> [(id: String, name: String)] {
        sources().map { (property($0, kTISPropertyInputSourceID), property($0, kTISPropertyLocalizedName)) }
    }

    /// Selects the source with `id`, or the next enabled one (German ⇄ U.S. with two).
    static func select(_ id: String?) {
        let sources = sources()
        let ids = sources.map { property($0, kTISPropertyInputSourceID) }
        let wanted = id.flatMap { $0.isEmpty ? nil : $0 } ?? next(after: property(current, kTISPropertyInputSourceID), in: ids)
        guard let index = ids.firstIndex(of: wanted) else {
            log.error("input source not enabled id=\(wanted, privacy: .public)")
            return
        }
        TISSelectInputSource(sources[index])
        log.info("input selected id=\(wanted, privacy: .public)")
    }

    static func next(after current: String, in ids: [String]) -> String {
        guard !ids.isEmpty else { return current }
        return ids[((ids.firstIndex(of: current) ?? -1) + 1) % ids.count]
    }

    private static func sources() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        return TISCreateInputSourceList(filter, false).takeRetainedValue() as! [TISInputSource]
    }

    private static var current: TISInputSource { TISCopyCurrentKeyboardInputSource().takeRetainedValue() }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String {
        guard let raw = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
}

/// The physical type (ANSI / ISO / JIS) of the keyboard you're typing on. Read from the last key
/// event, which is the hotkey itself, so it needs no permission.
enum KeyboardType {
    static var current: String? { name(Int(LMGetKbdType())) }

    static func name(_ keyboardType: Int) -> String? {
        switch Int(KBGetLayoutType(Int16(truncatingIfNeeded: keyboardType))) {
        case kKeyboardANSI: "ansi"
        case kKeyboardISO: "iso"
        case kKeyboardJIS: "jis"
        default: nil
        }
    }
}

/// Global hotkeys via Carbon: no Accessibility permission, unlike an event tap.
/// Id 1 opens the deck; levels with their own shortcut get the ids after it.
enum HotKey {
    static var onPress: (UInt32) -> Void = { _ in }
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var handlerInstalled = false

    /// True doesn't make it ours alone: Carbon notifies every app that registered the combination, e.g. Raycast on ⌘Space.
    static func register(id: UInt32 = 1, code: UInt32, modifiers: UInt32) -> Bool {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                HotKey.onPress(hotKey.id)
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hotKey = EventHotKeyID(signature: OSType(0x4B43_5254), id: id) // 'KCRT'
        guard RegisterEventHotKey(code, modifiers, hotKey, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        refs[id] = ref
        return true
    }

    /// One shortcut, or all of them: off while Settings records a new one, so pressing the current one doesn't open the deck.
    static func unregister(id: UInt32? = nil) {
        for (key, ref) in refs where id == nil || key == id {
            UnregisterEventHotKey(ref)
            refs[key] = nil
        }
    }
}

/// Types text into the app in front, the way a keyboard would. That needs Accessibility access, which macOS
/// asks for once; without it, the text goes to the clipboard.
enum Typist {
    static var trusted: Bool { AXIsProcessTrusted() }

    static func askForAccess() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// `pid`: the app to type into while the deck still has the keyboard (Shift held); nil = whoever has it.
    @discardableResult static func type(_ text: String, to pid: pid_t?) -> Bool {
        guard trusted else { return false }
        let source = CGEventSource(stateID: .hidSystemState)
        for character in text { // one event per character keeps every emoji within the event's string limit
            let units = Array(String(character).utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return false }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
            }
        }
        return true
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Finder's Go to Folder, through its menu item: a simulated ⇧⌘G would depend on the keyboard layout.
/// It needs the same Accessibility access as `Typist`.
enum GoToFolder {
    static func open() {
        guard Typist.trusted else {
            Typist.askForAccess()
            return log.info("go to folder accessibility=false")
        }
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else {
            return log.error("go to folder failed: Finder isn't running")
        }
        DispatchQueue.global(qos: .userInteractive).async { // a Finder that hangs lets every call below wait for seconds
            let finder = AXUIElementCreateApplication(pid)
            // NSWorkspace would also open a window when Finder has none.
            AXUIElementSetAttributeValue(finder, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            let bar: AXUIElement? = attribute(kAXMenuBarAttribute, of: finder)
            // Its name is translated and its identifier is a number; ⇧⌘G is the same everywhere.
            let item = bar.map(children)?.lazy.flatMap(children).flatMap(children).first {
                attribute(kAXMenuItemCmdCharAttribute, of: $0) == "G"
                    && attribute(kAXMenuItemCmdModifiersAttribute, of: $0) == Int(AXMenuItemModifiers.shift.rawValue)
            }
            let result = item.map { AXUIElementPerformAction($0, kAXPressAction as CFString) }
            if result == .success { return log.info("go to folder opened") }
            log.error("go to folder failed item=\(item != nil, privacy: .public) result=\(result?.rawValue ?? 0, privacy: .public)")
        }
    }

    private static func attribute<T>(_ name: String, of element: AXUIElement) -> T? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value as? T
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] { attribute(kAXChildrenAttribute, of: element) ?? [] }
}

/// Other apps that also react to a shortcut. macOS lets several register the same one, and then typing goes
/// nowhere after the deck closes, so Settings warns.
enum HotkeyConflicts {
    /// Carbon key code and modifier mask → the app that uses them too, if any.
    static func app(using code: UInt32, modifiers: UInt32) -> String? {
        // Raycast stores its own as e.g. "Command-49"; it only competes while it runs.
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos").isEmpty,
           let raycast = UserDefaults(suiteName: "com.raycast.macos")?.string(forKey: "raycastGlobalHotkey"),
           let parsed = parse(raycast), parsed.code == code, parsed.modifiers == modifiers {
            return "Raycast"
        }
        // Spotlight: symbolic hotkey 64, parameters [character, key code, modifier flags].
        if let hotkeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
           let spotlight = hotkeys["64"] as? [String: Any], (spotlight["enabled"] as? Bool) ?? false,
           let parameters = (spotlight["value"] as? [String: Any])?["parameters"] as? [Int], parameters.count == 3,
           UInt32(parameters[1]) == code, carbon(NSEvent.ModifierFlags(rawValue: UInt(parameters[2]))) == modifiers {
            return "Spotlight"
        }
        return nil
    }

    static func parse(_ raycast: String) -> (code: UInt32, modifiers: UInt32)? {
        let parts = raycast.split(separator: "-")
        guard let last = parts.last, let code = UInt32(last) else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts.dropLast() {
            switch part {
            case "Command": flags.insert(.command)
            case "Option": flags.insert(.option)
            case "Control": flags.insert(.control)
            case "Shift": flags.insert(.shift)
            default: return nil
            }
        }
        return (code, carbon(flags))
    }

    static func carbon(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask = 0
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.control) { mask |= controlKey }
        if flags.contains(.shift) { mask |= shiftKey }
        return UInt32(mask)
    }
}
