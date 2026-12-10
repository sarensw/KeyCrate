import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// KeyCrate's window, a keyboard configurator: the deck of the keyboard you type on first, then extensions and settings,
/// on a rail like Bazecor's. Every change saves immediately.
struct SettingsView: View {
    @Bindable var store: Store
    let preview: (String?) -> Void   // show a real 9 × 4 deck as a deck has it, or as General has it (nil), for a few seconds
    let hotkeyChanged: () -> Void
    @State private var page = Page.launch.page
    @State private var deckID = Page.launch.deck   // nil: the deck your keyboard shows
    @State private var newDeck = false

    enum Page: Hashable {
        case decks, installed, browse, general, keyboards

        var title: String {
            switch self {
            case .decks: "Decks"
            case .installed: "Installed"
            case .browse: "Browse"
            case .general: "General"
            case .keyboards: "Keyboards"
            }
        }

        /// dev: `--settings keyboards` or `--settings deck:dygma-raise` opens on that page.
        static var launch: (page: Page, deck: String?) {
            let args = CommandLine.arguments
            guard let i = args.firstIndex(of: "--settings"), let spec = args.dropFirst(i + 1).first, !spec.hasPrefix("--") else { return (.decks, nil) }
            switch spec {
            case "general": return (.general, nil)
            case "keyboards": return (.keyboards, nil)
            case "installed": return (.installed, nil)
            case "browse": return (.browse, nil)
            default: return (.decks, spec.hasPrefix("deck:") ? String(spec.dropFirst(5)) : nil)
            }
        }
    }

    var body: some View {
        if let error = store.error {
            // Saving is off until the file parses again, so nothing gets overwritten.
            ContentUnavailableView("config.json has an error", systemImage: "exclamationmark.triangle", description: Text(error))
                .frame(width: 520, height: 320)
        } else {
            // ponytail: a rail of our own, not NavigationSplitView's sidebar, which won't go narrower than 144 pt.
            HStack(spacing: 0) {
                rail
                    .frame(width: 84)
                    .background { Rectangle().fill(.quaternary.opacity(0.5)).ignoresSafeArea() }
                Divider().ignoresSafeArea()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onChange(of: store.config) { store.save() }
            .sheet(isPresented: $newDeck) {
                NewDeckSheet(store: store) { deckID = $0; page = .decks }
            }
        }
    }

    /// Decks first, extensions next, settings at the bottom.
    private var rail: some View {
        VStack(spacing: 6) {
            RailButton(title: "Decks", symbol: "keyboard", on: page == .decks) { page = .decks }
            RailButton(title: "Extensions", symbol: "puzzlepiece.extension", on: [.installed, .browse].contains(page)) { page = .installed }
            Spacer()
            RailButton(title: "Settings", symbol: "gearshape", on: [.general, .keyboards].contains(page)) { page = .general }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    /// The deck you picked, else the one your keyboard shows.
    private var shownDeck: String? {
        let typing = store.config.deckShown(on: store.config.keyboard(typing: KeyboardType.current, types: store.layouts.compactMapValues(\.type)))
        return [deckID, typing].compactMap { $0 }.first { store.layouts[$0] != nil } ?? store.deckIDs.first
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .decks:
            if let id = shownDeck {
                DeckPage(store: store, id: id, preview: preview, hotkeyChanged: hotkeyChanged, open: { deckID = $0 }, newDeck: { newDeck = true })
            }
        case .installed, .browse:
            Group {
                if page == .installed { InstalledPane(store: store) } else { BrowsePane(store: store) }
            }
            .toolbar { ToolbarItem(placement: .principal) { tabs(.installed, .browse) } }
        case .general, .keyboards:
            Group {
                if page == .general { GeneralPane(store: store, preview: preview, hotkeyChanged: hotkeyChanged) } else { KeyboardsPane(store: store) }
            }
            .toolbar { ToolbarItem(placement: .principal) { tabs(.general, .keyboards) } }
        }
    }

    private func tabs(_ pages: Page...) -> some View {
        Picker("Show", selection: $page) {
            ForEach(pages, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// Icon over name, and all of it lights up for the page you're on, like Bazecor's.
private struct RailButton: View {
    let title: String
    let symbol: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Color.accentColor : .secondary)
            .frame(width: 68, height: 56)
            .background(on ? Color.accentColor.opacity(0.15) : hover ? Color.primary.opacity(0.06) : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A magnifying glass, the text, and a button that clears it: the search in Browse and in a deck's list of actions.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// A deck of your own: a blank grid, or a copy of any deck to change.
private struct NewDeckSheet: View {
    @Bindable var store: Store
    let created: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "My Deck"
    @State private var from: String?   // nil = a blank grid
    @State private var columns = 4
    @State private var rows = 3

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Form {
                TextField("Name", text: $name)
                Picker("Start from", selection: $from) {
                    Text("A blank grid").tag(String?.none)
                    ForEach(store.deckIDs, id: \.self) { Text(store.name($0)).tag(String?.some($0)) }
                }
                if from == nil {
                    Stepper("Columns: \(columns)", value: $columns, in: 1...12)
                    Stepper("Rows: \(rows)", value: $rows, in: 1...8)
                    Text("Keys sit where they sit on your keyboard: 3 × 3 is Q W E, A S D, Z X C. You can change each one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Import a File…", action: importFile)
                    .help("A layout exported from KeyCrate, or keyboard-layout-editor.com's Download JSON")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 420)
    }

    /// A KeyCrate layout file, or a keyboard-layout-editor.com one.
    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let layout = try (try? JSONDecoder().decode(Layout.self, from: data))
                ?? KLE.layout(data, name: url.deletingPathExtension().lastPathComponent, labels: KeyLabels.labels(keyboard: .ansi))
            let id = store.addDeck(layout.normalized())
            dismiss()
            created(id)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func create() {
        var layout = from.flatMap { store.layouts[$0] } ?? Layout.grid(name: name, columns: columns, rows: rows)
        layout.name = name.trimmingCharacters(in: .whitespaces)
        layout.type = nil
        layout.author = nil
        let id = store.addDeck(layout.normalized())
        if let from { store.config.decks[id] = store.config.decks[from] }
        dismiss()
        created(id)
    }
}

extension Store {
    /// Every deck there is: the bundled and your own layouts, by name.
    var deckIDs: [String] { layouts.keys.sorted { name($0) < name($1) } }
    func name(_ id: String) -> String { layouts[id]?.name ?? id }
    /// A keyboard's deck, or a grid of your own.
    func symbol(_ id: String) -> String { layouts[id]?.type == nil ? "square.grid.3x3.fill" : "keyboard.fill" }
}

// MARK: - The look of every page

/// A white symbol on a colored square, like System Settings' icons. An emoji shows as it is.
struct Tile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                if symbol.allSatisfy(\.isASCII) {
                    Image(systemName: symbol).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(.white)
                } else {
                    Text(symbol).font(.system(size: size * 0.6))
                }
            }
    }
}

/// The top of a page: its icon, its name, and in a sentence what it's for.
struct PageHeader<Icon: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.body.weight(.regular)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .textCase(nil)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A word in a small tinted capsule: "Typing now", "Built in".
struct Badge: View {
    let text: String
    var color: Color = .secondary

    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// Lays its views out left to right, and wraps like text when a row is full.
struct FlowLayout: SwiftUI.Layout { // SwiftUI's: KeyCrate's own Layout is a deck's
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(in: proposal.width ?? .infinity, subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(in: bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, row) = (0, y + row + spacing, 0) }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
        }
        return frames
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Bindable var store: Store
    let preview: (String?) -> Void
    let hotkeyChanged: () -> Void
    @State private var skillAdded = FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/skills/keycrate/SKILL.md").path)
    @State private var activated = 0 // counts KeyCrate coming back to the front, where Raycast's shortcut may have changed meanwhile

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    HotkeyRecorder(hotkey: $store.config.hotkey, layout: store.layouts[store.config.keyboard], changed: hotkeyChanged)
                }
                if let app = conflict {
                    Label("\(app) uses this shortcut too. Pick another one here or in \(app), or your typing goes nowhere after the deck closes.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Picker("Show decks on", selection: $store.config.screen) {
                    Text("The screen with the mouse").tag(ScreenChoice.mouse)
                    Text("The main screen").tag(ScreenChoice.main)
                }
                LoginItemToggle()
            } header: {
                VStack(alignment: .leading, spacing: 22) {
                    PageHeader(title: "General", subtitle: "Press \(HotkeyRecorder.display(store.config.hotkey)), then a key. Apps, links, emoji and more, each one key away.") {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    }
                    Text("Opening the deck")
                }
            }
            Section {
                Picker("Look", selection: $store.config.look.then { preview(nil) }) {
                    ForEach(Look.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                GlassNote(look: store.config.look)
                Picker("Appearance", selection: $store.config.appearance.then { preview(nil) }) {
                    Text("Dark").tag(Appearance.dark)
                    Text("Light").tag(Appearance.light)
                    Text("Like macOS").tag(Appearance.system)
                }
                .pickerStyle(.segmented)
                LabeledContent("Preview") { Button("Show on Screen") { preview(nil) } }
                Slider(value: $store.config.size.then { preview(nil) }, in: 32...96, step: 2) {
                    Text("Key size")
                } onEditingChanged: { _ in
                    preview(nil)
                }
            } header: {
                Text("Look")
            } footer: {
                Text("Your default. A deck, a key or a few keys can use another look.")
            }
            Section("While the deck is open") {
                Toggle("Show only keys with an action", isOn: $store.config.hideUnassigned)
                Toggle(isOn: $store.config.silent) {
                    Text("Silent mode")
                    Text("One empty key instead of the keyboard, for keys you know by heart")
                }
                LabeledContent("Several keys in a row") {
                    Text("Hold Shift").foregroundStyle(.secondary)
                }
            }
            Section("Your setup") {
                LabeledContent("Config file") {
                    Button("Open config.json") { NSWorkspace.shared.open(Store.configURL) }
                }
            }
            Section {
                LabeledContent("Claude Code") {
                    Button(skillAdded ? "Added" : "Add the KeyCrate Skill", action: addSkill).disabled(skillAdded)
                }
            } header: {
                Text("AI assistants")
            } footer: {
                Text("Then ask it: \u{201C}put CPU on O\u{201D}. It changes keys with the keycrate command, and installs extensions only after you click Install here. The command is \(Bundle.main.executablePath ?? "KeyCrate").")
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in activated += 1 }
    }

    /// Copies the bundled skill to ~/.claude/skills/keycrate, where Claude Code finds it.
    private func addSkill() {
        guard let source = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "skill/keycrate") else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/skills/keycrate")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dir.appending(path: "SKILL.md"))
            try FileManager.default.copyItem(at: source, to: dir.appending(path: "SKILL.md"))
            skillAdded = true
        } catch {
            NSSound.beep()
        }
    }

    private var conflict: String? {
        _ = activated // checked again each time KeyCrate comes back
        guard let layout = store.layouts[store.config.keyboard], let parsed = store.config.parsedHotkey(in: layout) else { return nil }
        return HotkeyConflicts.app(using: parsed.code, modifiers: parsed.modifiers)
    }
}

/// Click, then type the new shortcut. Esc cancels.
struct HotkeyRecorder: View {
    @Binding var hotkey: String
    let layout: Layout?
    let changed: () -> Void
    @State private var monitor: Any?
    @State private var lost: String? // the app that came to the front while recording, which may have caught the keys

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Button(monitor == nil ? Self.display(hotkey) : "Type a shortcut…") {
                monitor == nil ? start() : stop()
            }
            .frame(minWidth: 140)
            if let lost {
                Text("\(lost) came to the front, so KeyCrate didn't get those keys.")
                    .font(.caption).foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            }
        }
        // While recording, KeyCrate's shortcuts are off; every way out of it must turn them back on.
        .onDisappear { if monitor != nil { stop() } }
        // Settings is kept when it closes, so onDisappear doesn't run then.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in if monitor != nil { stop() } }
        // Another app's shortcut caught the keys, like Raycast's, and brought it to the front: the keys never come.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { note in
            guard monitor != nil, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            lost = app.localizedName ?? "Another app"
            stop()
        }
    }

    private func start() {
        lost = nil
        HotKey.unregister() // pressing the current one must not open the deck now
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty, let key = layout?.keys.first(where: { $0.code == Int(event.keyCode) })?.label?.lowercased() else {
                NSSound.beep() // a shortcut needs a modifier and a key the layout knows
                return nil
            }
            var parts: [String] = []
            if flags.contains(.control) { parts.append("ctrl") }
            if flags.contains(.option) { parts.append("opt") }
            if flags.contains(.shift) { parts.append("shift") }
            if flags.contains(.command) { parts.append("cmd") }
            hotkey = (parts + [key]).joined(separator: "+")
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        changed()
    }

    /// "cmd+opt+space" → "⌥⌘ Space", the way macOS writes shortcuts.
    static func display(_ hotkey: String) -> String {
        guard !hotkey.isEmpty else { return "None" }
        let parts = hotkey.lowercased().split(separator: "+").map(String.init)
        let symbols: [(String, [String])] = [("⌃", ["ctrl", "control"]), ("⌥", ["opt", "option", "alt"]), ("⇧", ["shift"]), ("⌘", ["cmd", "command"])]
        let mods = symbols.filter { parts.contains(where: $0.1.contains) }.map(\.0).joined()
        let key = parts.last { part in !symbols.contains { $0.1.contains(part) } } ?? ""
        return mods + " " + (key.count == 1 ? key.uppercased() : key.capitalized)
    }
}

/// Open at login, through the system's own login items.
private struct LoginItemToggle: View {
    @State private var on = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Toggle("Open KeyCrate at login", isOn: Binding(get: { on }, set: { want in
            do {
                if want { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            on = SMAppService.mainApp.status == .enabled
        }))
        if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
    }
}

// MARK: - Keyboards

/// Which deck each keyboard shows. Starts from the keyboard: when I type on the Raise, show this deck.
private struct KeyboardsPane: View {
    @Bindable var store: Store

    var body: some View {
        Form {
            Section {
                ForEach(store.deckIDs.filter { store.layouts[$0]?.type != nil }, id: \.self) { id in
                    keyboard(id)
                }
            } header: {
                VStack(alignment: .leading, spacing: 22) {
                    PageHeader(title: "Keyboards", subtitle: "Each keyboard shows a deck of its own. \(HotkeyRecorder.display(store.config.hotkey)) opens the one you're typing on.") {
                        Tile(symbol: "keyboard.fill", color: .blue, size: 48)
                    }
                    Text("Your keyboards")
                }
            } footer: {
                Text("KeyCrate tells keyboards apart by their ANSI, ISO or JIS shape. One deck can serve several keyboards.")
            }
            Section {
                Picker("Any other keyboard shows", selection: $store.config.keyboard) {
                    ForEach(store.deckIDs, id: \.self) { Text(store.name($0)).tag($0) }
                }
            } footer: {
                Text("Also used when KeyCrate can't tell which keyboard you're typing on.")
            }
        }
        .formStyle(.grouped)
    }

    /// "ANSI · Raise by Dygma, connected": the keyboards on this Mac with this deck's shape.
    private func connected(_ id: String) -> String {
        let shape = store.layouts[id]?.type ?? ""
        let names = Keyboards.connected().filter { $0.shape?.rawValue == shape }
            .map { $0.isBuiltIn ? "built-in" + ($0.language.map { ", \($0) keycaps" } ?? "") : [$0.name, $0.manufacturer].compactMap { $0 }.joined(separator: " by ") }
        return ([shape.uppercased()] + (names.isEmpty ? [] : [names.joined(separator: "; ") + ", connected"])).joined(separator: " · ")
    }

    @ViewBuilder private func keyboard(_ id: String) -> some View {
        let owned = store.config.keyboards.contains(id)
        let typing = owned && store.config.keyboard(typing: KeyboardType.current, types: store.layouts.compactMapValues(\.type)) == id
        Toggle(isOn: Binding(get: { owned }, set: { on in
            store.config.keyboards.removeAll { $0 == id }
            if on { store.config.keyboards.append(id) }
        })) {
            HStack(spacing: 10) {
                Tile(symbol: "keyboard.fill", color: owned ? .indigo : .gray.opacity(0.55), size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(store.name(id))
                        if typing { Badge("Typing now", color: .green) }
                    }
                    Text(connected(id)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if owned {
            Picker("Shows", selection: Binding(get: { store.config.deckShown(on: id) }, set: { deck in
                store.config.shows[id] = deck == id ? nil : deck
            })) {
                ForEach(store.deckIDs, id: \.self) { Text(store.name($0)).tag($0) }
            }
            .padding(.leading, 38) // under the keyboard's name
        }
    }
}
