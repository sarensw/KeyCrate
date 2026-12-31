import AppKit
import Carbon
import CoreServices
import SwiftUI
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "lifecycle")

@main
struct KeyCrateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    init() {
        // `KeyCrate keys`, `KeyCrate set o system-stats/cpu`: the command line asks the running app, then quits.
        if let name = CommandLine.arguments.dropFirst().first, Command.names.contains(name) {
            exit(Command.send(Array(CommandLine.arguments.dropFirst())))
        }
    }

    var body: some Scene {
        MenuBarExtra("KeyCrate", image: "keycrate") {
            Button("Show Deck (\(app.deck.hotkey))") { app.show() }
            Button("Settings…") { app.openSettings() }
            Divider()
            Button("Quit KeyCrate") { NSApp.terminate(nil) }
        }
    }
}

/// Borderless panels refuse key status by default; the deck needs it to receive key presses.
final class Panel: NSPanel {
    /// A preview for Settings: it takes neither your typing nor clicks, whatever AppKit would hand it.
    var onlyToLookAt = false { didSet { ignoresMouseEvents = onlyToLookAt } }
    override var canBecomeKey: Bool { !onlyToLookAt }
    /// The panel's edge is clear room for the plate's shadow; `Spot` keeps the plate itself on screen,
    /// so AppKit must not push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    // Closing hands key focus back to whoever held it before the deck. With another app on the same hotkey
    // (Raycast on ⌘Space), that is its hidden window and your typing goes nowhere. KeyCrate can't fix that from
    // here: macOS refuses its activation, so the cure is a hotkey nobody else uses (README).
}

/// Everything the deck's main level and size come from. While it stays the same, the hidden panel already shows it.
private struct Inputs: Equatable {
    var deck: String
    var config: Config
    var layout: Layout?
    var extensions: [String: Extension]
    var labels: String          // the input source the legends follow
    var keyboardType: String?   // a free deck takes the shape of the keyboard typed on
    var screen: CGSize?         // the visible part of the deck's screen, which may shrink the deck
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let deck = Deck()
    private let host = ExtensionHost()
    private var ticking: Timer?           // a tick a second for the extensions, while the deck shows
    private var panel: Panel!
    private var shelf: NSPanel!                 // silent mode's key on screen; the panel under it only takes your key press
    private var settings: NSWindow?
    private var registeredHotkey: String?
    private var lingering = false               // silent mode: the shelf still shows the key, but your typing is back in your app
    private var holding: Timer?                 // a key ran with Shift down: the deck stays until Shift comes up
    private var front: String?                  // the last thing opened meanwhile: it comes to the front when Shift comes up
    private var pendingHide: DispatchWorkItem?
    private var levelHotkeys: [UInt32: String] = [:]  // hotkey id → the level it opens
    private var prepared: Inputs?               // what the panel shows on its main level; while ⌘Space wants the same, it only goes on screen
    private var showing: ContinuousClock.Instant?  // ⌘Space came: until the deck is really on screen

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Non-activating: the app you came from stays frontmost, so focus returns to it on close.
        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: PanelView(deck: deck, store: store) { [weak self] in self?.settingsFromDeck() })
        // A borderless NSPanel never becomes key: after a press, the panel hands your typing back and the key stays here.
        shelf = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        shelf.level = .floating
        shelf.collectionBehavior = panel.collectionBehavior
        shelf.backgroundColor = .clear
        shelf.isOpaque = false
        shelf.hasShadow = false
        shelf.hidesOnDeactivate = false
        shelf.ignoresMouseEvents = true
        shelf.contentView = NSHostingView(rootView: ShelfView(deck: deck, store: store))
        signal(SIGPIPE, SIG_IGN) // an extension that quits early must not take KeyCrate down with it
        host.onMessage = { [weak self] in self?.received($1, from: $0) }
        Command.listen(store: store)
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, let start = showing, panel.occlusionState.contains(.visible) else { return }
            showing = nil
            log.info("deck on screen ms=\((ContinuousClock.now - start) / .milliseconds(1), privacy: .public)")
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, !lingering, holding == nil else { return }
            hide()
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, panel.isVisible else { return event }
            // A key that never shows up here (Escape?) was taken before KeyCrate got it, e.g. by another app's event tap.
            log.debug("deck received code=\(event.keyCode, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public)")
            guard panel.isKeyWindow else { return event }
            press(event)
            return nil
        }
        HotKey.onPress = { [weak self] id in
            guard let self else { return }
            if let level = levelHotkeys[id] { panel.isKeyWindow && deck.level?.id == level ? hide() : show(level: level) } else { toggle() }
        }
        reload()
        watchFiles()
        // Legends and size also come from outside KeyCrate. Delivered even while KeyCrate isn't the active app.
        for name in [kTISNotifySelectedKeyboardInputSourceChanged, kTISNotifyEnabledKeyboardInputSourcesChanged] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(refresh), name: Notification.Name(name! as String),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // dev: `--dark` for screenshots of Settings in dark mode, without changing the Mac's appearance
        if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        ready() // the first ⌘Space shouldn't pay for SwiftUI's first layout either
        log.info("launched")
        // dev: open without the hotkey; `--show 0.5` half a second later, like a ⌘Space; `--level level-2` on a level
        if let i = CommandLine.arguments.firstIndex(of: "--show") {
            let delay = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Double.init) ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
                show(level: CommandLine.arguments.firstIndex(of: "--level").flatMap { CommandLine.arguments.dropFirst($0 + 1).first })
            }
        }
        if CommandLine.arguments.contains("--settings") { openSettings() }
        // dev: `--show --press r` presses R a second later, without touching the keyboard
        if let i = CommandLine.arguments.firstIndex(of: "--press"), let label = CommandLine.arguments.dropFirst(i + 1).first,
           let code = deck.layout.code(for: label),
           let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                        context: nil, characters: label, charactersIgnoringModifiers: label, isARepeat: false, keyCode: UInt16(code)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.postEvent(event, atStart: false) }
        }
    }

    private func reload() {
        store.load()
        deck.message = store.error // keeps showing the last good keyboard and actions
        if store.config.hotkey != registeredHotkey { registerHotkey() }
    }

    /// Edits from outside KeyCrate (an editor, a script) apply right away, so ⌘Space never has to read the files.
    /// Settings and the command line save theirs, which brings them here too.
    private func watchFiles() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let changed: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let app = Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue()
            app.reload()
            app.ready()
        }
        // Where links lead too: dotfiles often keep these in a repo.
        let paths = Set([Store.dir, Store.configURL.resolvingSymlinksInPath().deletingLastPathComponent(),
                         Store.dir.appending(path: "layouts"), Store.dir.appending(path: "extensions")]
            .map { $0.resolvingSymlinksInPath().path }.filter { FileManager.default.fileExists(atPath: $0) })
        // ponytail: runs as long as the app does, so it's never stopped or released.
        guard let stream = FSEventStreamCreate(nil, changed, &context, Array(paths) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.3, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return log.error("config not watched") }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    /// Everything the deck's content and size come from, for the deck ⌘Space would show now.
    private func inputs(deck id: String) -> Inputs {
        Inputs(deck: id, config: store.config, layout: store.layouts[id], extensions: store.extensions,
               labels: MainActor.assumeIsolated { KeyLabels.currentInputSourceID }, keyboardType: KeyboardType.current,
               screen: deckScreen?.visibleFrame.size)
    }

    /// While the deck is hidden: has it show what the next ⌘Space wants, so that showing it is only ordering it in.
    private func ready() {
        guard !panel.isVisible else { return }
        let id = store.config.deckShown(on: keyboard(typing: KeyboardType.current))
        guard prepared != inputs(deck: id) else { return }
        deck.level = nil
        prepare(keyboard: id)
        // What the extensions' keys show is drawn now, not after the deck is on screen: app icons, the layout's name.
        // They run until they've been quiet for half a second; what they showed stays (Store.faces).
        startExtensions()
        host.stopAll()
        log.info("deck readied keyboard=\(id, privacy: .public)")
    }

    @objc private func refresh() {
        prepared = nil
        ready()
    }

    func registerHotkey() {
        let config = store.config
        let layout = store.shortcutLayout
        let ok = layout.flatMap { config.parsedHotkey(in: $0) }.map { HotKey.register(code: $0.code, modifiers: $0.modifiers) } ?? false
        registeredHotkey = config.hotkey
        deck.hotkey = ok ? config.hotkey : "\(config.hotkey) unavailable"
        log.info("hotkey combo=\(config.hotkey, privacy: .public) registered=\(ok, privacy: .public)")
        // Levels with their own shortcut open the deck right on them.
        for id in levelHotkeys.keys { HotKey.unregister(id: id) }
        levelHotkeys = [:]
        for (i, level) in config.levels.enumerated() {
            guard let hotkey = level.hotkey, let layout, let parsed = Config.parse(hotkey, in: layout) else { continue }
            let id = UInt32(2 + i)
            if HotKey.register(id: id, code: parsed.code, modifiers: parsed.modifiers) { levelHotkeys[id] = level.id }
            log.info("level hotkey level=\(level.id, privacy: .public) combo=\(hotkey, privacy: .public)")
        }
    }

    /// Puts a keyboard on the deck and fits the panel to the screen.
    private func prepare(keyboard id: String) {
        prepared = nil
        guard let file = store.layouts[id] else { return say("Keyboard \"\(id)\" not found") }
        // Text Input Sources only work on the main thread, where the deck is always prepared.
        let settings = store.config.deck(id)
        let layout = MainActor.assumeIsolated { DeckLabels.layout(file, settings: settings) }
        deck.keyboard = id
        deck.hideUnassigned = store.config.hideUnassigned
        deck.hidden = Set(settings.hidden.map { $0.lowercased() })
        deck.silent = store.config.silent
        put(layout, look: settings)
        fit()
        prepared = deck.level == nil ? inputs(deck: id) : nil
    }

    private func put(_ layout: Layout, look settings: DeckSettings) {
        deck.layout = layout
        deck.levels = store.config.levels
        deck.actions = store.config.actions(in: layout, level: deck.level?.id)
        deck.look = settings.look ?? store.config.look
        deck.appearance = settings.appearance ?? store.config.appearance
        deck.extensions = store.extensions
    }

    /// Sizes the panel to what it shows, the keyboard or silent mode's shelf, and puts it on the deck's spot,
    /// or, as a preview, at the bottom of a screen.
    private func fit(bottomOf previewScreen: NSScreen? = nil, unit: CGFloat? = nil) {
        deck.unit = unit ?? store.config.size
        panel.hasShadow = false // the plate casts its own shadow, in its own shape
        let view = panel.contentView!
        // SwiftUI applies deck changes on its next pass; without this, fittingSize measures the last state
        // and the panel then grows from its top-left corner, off center.
        view.layoutSubtreeIfNeeded()
        var size = view.fittingSize
        guard let screen = (previewScreen ?? deckScreen)?.visibleFrame else { return }
        let scale = min(1, screen.width * 0.95 / size.width, screen.height * 0.9 / size.height)
        if scale < 1 { // never bigger than the screen, e.g. a big key size on the laptop display
            deck.unit *= scale
            view.layoutSubtreeIfNeeded()
            size = view.fittingSize
        }
        panel.setContentSize(size)
        place(bottomOf: previewScreen)
    }

    /// Puts the panel on the deck's spot. That can follow the pointer, the panel's size can't.
    private func place(bottomOf previewScreen: NSScreen? = nil) {
        guard let screen = (previewScreen ?? deckScreen)?.visibleFrame else { return }
        let settings = store.config.deck(deck.keyboard)
        // The panel holds clear room for the plate's shadow; the margin counts from the plate itself.
        let spot = previewScreen == nil ? settings.spot ?? .center : .bottom
        panel.setFrameOrigin(spot.origin(for: panel.frame.size, in: screen, margin: settings.margin ?? 16, mouse: NSEvent.mouseLocation,
                                         slack: DeckMetrics(unit: deck.unit).margin))
        shelf.setFrame(panel.frame, display: false)
    }

    /// The screen decks show up on.
    private var deckScreen: NSScreen? {
        store.config.screen == .main ? NSScreen.screens.first
            : NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    /// The keyboard to show for a physical keyboard type, among the ones you own.
    private func keyboard(typing type: String?) -> String {
        store.config.keyboard(typing: type, types: store.layouts.compactMapValues(\.type))
    }

    private func toggle() {
        panel.isKeyWindow ? hide() : show() // a lingering shelf isn't key: the hotkey opens a fresh one
    }

    func show(level: String? = nil) {
        let start = ContinuousClock.now
        hide() // fresh every time, e.g. when the shelf is still showing the last key
        showing = start
        panel.onlyToLookAt = false
        let type = KeyboardType.current
        let id = store.config.deckShown(on: keyboard(typing: type))
        // Usually the hidden panel shows this deck already, and only goes on screen. Rebuilding and redrawing all of it
        // on every ⌘Space, in an app macOS had swapped out meanwhile, is what made the deck take a second.
        let reused = prepared == inputs(deck: id)
        if reused { place() } else { prepare(keyboard: id) }
        if let wanted = store.config.level(level) { open(level: wanted) } // like its key on the deck
        panel.makeKeyAndOrderFront(nil)
        if deck.silent { shelf.orderFrontRegardless() }
        // The extensions follow the first frame, which shows what they showed last: right after Core Animation
        // (order 2,000,000) commits it. Starting them can take long in an app that was swapped out.
        let later = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001) { [self] _, _ in
            guard panel.isVisible else { return } // closed again meanwhile
            startExtensions()
            // The first tick soon, so live keys fill in right away; then once a second.
            let timer = Timer(fire: Date().addingTimeInterval(0.4), interval: 1, repeats: true) { [weak self] _ in self?.host.tick() }
            RunLoop.main.add(timer, forMode: .common)
            ticking?.invalidate() // two quick ⌘Spaces run this twice
            ticking = timer
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), later, .commonModes)
        let ms = (ContinuousClock.now - start) / .milliseconds(1)
        log.info("deck shown keyboard=\(self.deck.keyboard, privacy: .public) type=\(type ?? "unknown", privacy: .public) reused=\(reused, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public) faces=\(self.store.faces.count, privacy: .public) ms=\(ms, privacy: .public)")
    }

    private func hide() {
        showing = nil
        pendingHide?.cancel()
        lingering = false
        holding?.invalidate()
        holding = nil
        front = nil
        guard panel.isVisible || shelf.isVisible else { return }
        panel.orderOut(nil)
        shelf.orderOut(nil)
        ticking?.invalidate()
        ticking = nil
        host.stopAll()
        deck.pressed = nil
        deck.level = nil
        deck.message = store.error
        log.info("deck hidden")
        DispatchQueue.main.async { [weak self] in self?.ready() } // e.g. back from a level, for the next ⌘Space
    }

    /// While Shift is down, the deck stays open and keeps the keyboard, whatever an app it opened does.
    /// That app may get Shift coming up, so the deck looks for it instead of waiting to be told.
    private func hold() {
        guard holding == nil else { return }
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !NSEvent.modifierFlags.contains(.shift) {
                letGo()
            } else if !panel.isKeyWindow {
                panel.makeKeyAndOrderFront(nil)
                if panel.isKeyWindow { log.info("deck took the keyboard back") }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holding = timer
    }

    /// Shift came up: the deck closes, and what was opened last comes to the front, as if opened one after the other.
    private func letGo() {
        let last = front
        hide()
        log.info("shift up front=\(last != nil, privacy: .public)")
        if let app = last.flatMap(Actions.app(for:)) { NSWorkspace.shared.openApplication(at: app, configuration: .init()) }
    }

    private func hide(after seconds: Double) {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Silent mode: the key stays on screen a moment longer, but your typing goes back to your app right away.
    /// Ordering out is the only way the panel gives it back; the shelf window over it stays as it is.
    private func handBack() {
        lingering = true // losing key status must not close the shelf early
        holding?.invalidate() // or it takes the keyboard back
        holding = nil
        panel.orderOut(nil)
    }

    /// A toast on the deck. Silent mode's shelf has no room for one, so the keyboard comes back with it.
    private func say(_ message: String) {
        deck.message = message
        if deck.silent {
            fit()
            prepared = nil
        }
    }

    private func settingsFromDeck() {
        hide()
        openSettings()
    }

    /// Tells each extension about every key with one of its actions, on every level and deck, so all of them show
    /// what they should, here and in Settings. A key is its face id to the extension (KeyAction.face).
    private func startExtensions() {
        var told = Set<String>()
        for action in store.config.keys.values + store.config.levels.flatMap(\.keys.values) {
            guard let face = action.face, told.insert(face).inserted, let ref = action.extensionRef, let ext = store.extensions[ref.id] else { continue }
            host.send(ext, ["event": "appear", "key": face, "action": ref.action, "settings": action.settings ?? [:]])
        }
    }

    private func received(_ message: ExtensionMessage, from id: String) {
        if let target = message.open { // after a press (ExtensionHost checks), also once it closed the deck
            Actions.open(target, inBackground: holding != nil)
            if holding != nil { front = target }
        }
        if let text = message.type { type(text, held: holding != nil) } // after a press, from KeyCrate's own (ExtensionHost checks)
        guard message.key.hasPrefix(id + "/") else { return } // its own keys only: a face id starts with the extension's id
        var face = store.faces[message.key] ?? Live()
        if let title = message.title { face.title = title }
        if let symbol = message.symbol { face.symbol = symbol }
        if let level = message.level { face.level = level }
        if let icon = message.icon { face.icon = icon }
        if store.faces[message.key] != face { store.faces[message.key] = face }
    }

    private func press(_ event: NSEvent) {
        let code = Int(event.keyCode)
        if code == 53 { return hide() } // esc
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "," {
            return settingsFromDeck() // ⌘, like every Mac app's settings
        }
        // Each key press knows its keyboard; follow it if the deck guessed another one.
        if let raw = event.cgEvent?.getIntegerValueField(.keyboardEventKeyboardType), let type = KeyboardType.name(Int(raw)) {
            let id = store.config.deckShown(on: keyboard(typing: type))
            if id != deck.keyboard {
                prepare(keyboard: id)
                log.info("deck switched keyboard=\(id, privacy: .public) type=\(type, privacy: .public)")
            }
        }
        guard let action = deck.actions[code] else {
            // The shelf shows the key you hit, without an action: nothing ran, try another.
            if deck.showsShelf, deck.layout.keys.contains(where: { $0.code == code }) {
                deck.pressed = code
                return
            }
            return say("Key code \(code) has no action") // also how layout authors find codes
        }
        switch action.action { // levels change what the deck shows; it stays open
        case .level:
            guard let level = store.config.level(action.target) else { return say("Level \"\(action.target ?? "")\" not found") }
            return open(level: level)
        case .back:
            return open(level: nil)
        case .nextLevel, .previousLevel:
            return open(level: store.config.level(action.action == .nextLevel ? 1 : -1, from: deck.level?.id))
        default:
            break
        }
        let ref = action.extensionRef
        let ext = ref.flatMap { store.extensions[$0.id] }
        // Every key closes the deck, unless Shift is down: then it stays for more presses (volume, moving windows)
        // until Shift comes up. Holding the key repeats it, if its action says so (volume does, opening an app doesn't).
        // Go to Folder is for typing in, so it closes the deck either way.
        let held = event.modifierFlags.contains(.shift) && action.action != .goToFolder
        let repeats = ref.map { ext?.action($0.action)?.repeats == true } ?? true
        if event.isARepeat, !held || !repeats { return }
        if let ref {
            guard let ext, let face = action.face else { return say("Extension \(ref.id) is not installed") }
            // Before hiding: closing the deck closes the extension's stdin, and the press must get there first.
            host.send(ext, ["event": "press", "key": face, "action": ref.action, "settings": action.settings ?? [:]])
        }
        if deck.showsShelf { deck.pressed = code }
        if held {
            hold()
        } else if deck.showsShelf {
            handBack()
            hide(after: 0.5)
        } else {
            hide()
        }
        Actions.run(action)
        log.info("action ran kind=\(action.action.rawValue, privacy: .public) held=\(held, privacy: .public) shelf=\(self.deck.showsShelf, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public)")
    }

    /// Shows a level's keys, or the main level's.
    private func open(level: Level?) {
        deck.level = level
        deck.actions = store.config.actions(in: deck.layout, level: level?.id)
        prepared = nil
        if deck.hideUnassigned { fit() } // another level, another shape
        log.info("level opened id=\(level?.id ?? "main", privacy: .public)")
    }

    /// Into the app in front: right away while Shift keeps the deck open, else once the deck has handed the keyboard back.
    /// Without Accessibility access the text waits on the clipboard, and macOS asks for access once.
    private func type(_ text: String, held: Bool) {
        guard Typist.trusted else {
            Typist.copy(text)
            Typist.askForAccess()
            log.info("text copied accessibility=false")
            return
        }
        // secure=true: some app (a password field, Terminal's Secure Keyboard Entry) blocks typed events for everyone else.
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        log.info("text typed held=\(held, privacy: .public) app=\(app, privacy: .public) secure=\(IsSecureEventInputEnabled(), privacy: .public)")
        if held {
            Typist.type(text, to: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Typist.type(text, to: nil) }
        }
    }

    /// What you change in Settings, for real: the deck itself, as 9 × 4 of your own keys, for a few seconds.
    /// It has General's look, or a deck's own, and its keys are as big as the real deck's, which shrinks to fit the screen.
    /// At the bottom of Settings' screen, clicks go through it, and it never takes your typing.
    private func preview(_ id: String?) {
        if !panel.onlyToLookAt || !panel.isVisible { hide() } // going back and forth stays in place
        panel.onlyToLookAt = true
        prepared = nil
        var unit = store.config.size
        let real = id ?? store.config.deckShown(on: store.config.keyboard)
        if let file = store.layouts[real], let screen = deckScreen?.visibleFrame.size {
            let its = store.config.deck(real)
            let layout = MainActor.assumeIsolated { DeckLabels.layout(file, settings: its) }
            let hidden = Set(its.hidden.map { $0.lowercased() }), actions = store.config.actions(in: layout)
            let keys = layout.placed.filter { DeckView.isShown($0, hidden: hidden, hideUnassigned: store.config.hideUnassigned, actions: actions) }
            unit = DeckMetrics.unit(unit, for: keys, on: screen)
        }
        let own = id.map { store.config.deck($0) } ?? DeckSettings()
        deck.hideUnassigned = false
        deck.hidden = []
        deck.silent = false
        put(MainActor.assumeIsolated { DeckLabels.layout(.grid(name: "", columns: 9, rows: 4), settings: own) }, look: own)
        fit(bottomOf: settings?.screen ?? NSScreen.main, unit: unit)
        panel.orderFrontRegardless()
        hide(after: 6)
        log.info("previewed look=\(self.deck.look.rawValue, privacy: .public) appearance=\(self.deck.appearance.rawValue, privacy: .public) size=\(self.store.config.size, privacy: .public) unit=\(self.deck.unit, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public)")
    }

    func openSettings() {
        reload()
        if settings == nil {
            let view = SettingsView(store: store, preview: { [weak self] in self?.preview($0) },
                                    hotkeyChanged: { [weak self] in self?.registerHotkey() })
            let hosting = NSHostingController(rootView: view)
            hosting.sceneBridgingOptions = [.toolbars] // the deck picker, levels and tabs sit in the title bar
            let window = NSWindow(contentViewController: hosting)
            window.title = "KeyCrate"
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.styleMask.insert([.resizable, .fullSizeContentView])
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true // the rail runs up to the window's top, under its buttons
            window.contentMinSize = NSSize(width: 760, height: 560) // small screens, like a test VM's
            window.setContentSize(NSSize(width: 1280, height: 840)) // the deck, its panel and the inspector
            // dev: `--settings-size 1200x1400` for screenshots of whole pages
            if let i = CommandLine.arguments.firstIndex(of: "--settings-size"),
               let size = CommandLine.arguments.dropFirst(i + 1).first?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                window.setContentSize(NSSize(width: size[0], height: size[1]))
                window.center()
            } else {
                window.center()
                window.setFrameAutosaveName("KeyCrate") // restores where and how big you left it, if you did
            }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                NSApp.setActivationPolicy(.accessory) // back to menu bar only
                if let self, panel.onlyToLookAt { hide() } // a preview goes with Settings
            }
            settings = window
        }
        // A regular app while Settings is open: Dock icon, ⌘Tab, and the Edit menu text fields need for ⌘C/⌘V.
        NSApp.setActivationPolicy(.regular)
        // macOS refuses a plain activate() after ⌘, in the deck: Settings came up behind.
        // dev: screenshots (`--settings-size`) stay behind your windows and leave your typing where it is.
        if !CommandLine.arguments.contains("--settings-size") { NSApp.activate(ignoringOtherApps: true) }
        settings?.makeKeyAndOrderFront(nil)
    }
}
