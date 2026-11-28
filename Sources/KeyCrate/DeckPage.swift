import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One deck in Settings: how it looks, where it shows up, and its keys. Click a key to edit it.
struct DeckPage: View {
    @Bindable var store: Store
    let id: String
    var hotkeyChanged: () -> Void = {}
    var open: (String?) -> Void = { _ in }   // show another deck's page; nil = General
    @State private var selected: Int?        // the key being edited: its index in the layout
    @State private var group: Set<Int> = []  // more keys, ⌘- or ⇧-clicked: their look changes together
    @State private var snap = 0.25
    @State private var levelID: String?      // the level being edited; nil = the main one
    @State private var system = SystemState()

    var body: some View {
        if let file = store.layouts[id] {
            let layout = DeckLabels.layout(file, settings: store.config.deck(id))
            GeometryReader { geo in
                let width = geo.size.width - 40
                let units = (layout.placed.map { $0.x + $0.w }.max() ?? 1) - (layout.placed.map(\.x).min() ?? 0) + (store.isOwn(id) ? 2 : 0)
                // As big as fits next to the editor, up to 48 pt keys: the deck is about 1.11 key per unit plus its plate.
                let fit = (width - 330) / (units * 1.111 + 1.44)
                let sideBySide = fit >= 18
                let unit = sideBySide ? min(48, fit) : max(18, min(34, width / (units * 1.111 + 1.44)))
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        settings
                        Divider()
                        levelBar
                        keysBar(file)
                        palette
                        if sideBySide {
                            HStack(alignment: .top, spacing: 16) {
                                map(layout, unit: unit)
                                editor(layout).frame(width: 314)
                            }
                        } else {
                            map(layout, unit: unit)
                            editor(layout)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .onAppear {
                system = .read()
                // dev: `--select c` opens the deck page with C selected
                // dev: `--level emoji` opens the deck page on that level
                if let i = CommandLine.arguments.firstIndex(of: "--level") { levelID = CommandLine.arguments.dropFirst(i + 1).first }
                // dev: `--select c` opens the deck page with C selected, `--select q,w,e` with a set of keys
                if let i = CommandLine.arguments.firstIndex(of: "--select"), let legends = CommandLine.arguments.dropFirst(i + 1).first?.lowercased() {
                    let found = legends.split(separator: ",").compactMap { legend in layout.placed.firstIndex { $0.key.label?.lowercased() == String(legend) } }
                    selected = found.first
                    group = Set(found.dropFirst())
                }
            }
            .onChange(of: id) { selected = nil; group = [] }
        }
    }

    private var deck: Binding<DeckSettings> {
        Binding { store.config.deck(id) } set: { store.config.decks[id] = $0 }
    }

    private var settings: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Look").foregroundStyle(.secondary)
                Picker("Look", selection: deck.look) {
                    Text("Like General (\(store.config.look.title))").tag(Look?.none)
                    ForEach(Look.allCases, id: \.self) { Text($0.title).tag(Look?.some($0)) }
                }
                .labelsHidden().fixedSize()
                Text("Appearance").foregroundStyle(.secondary)
                Picker("Appearance", selection: deck.appearance) {
                    Text("Like General").tag(Appearance?.none)
                    Text("Dark").tag(Appearance?.some(.dark))
                    Text("Light").tag(Appearance?.some(.light))
                    Text("Like macOS").tag(Appearance?.some(.system))
                }
                .labelsHidden().fixedSize()
            }
            GridRow {
                Text("Key labels").foregroundStyle(.secondary)
                Picker("Key labels", selection: deck.labels) {
                    Text("Automatic").tag(String?.none)
                    ForEach(Input.enabled(), id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                }
                .labelsHidden().fixedSize()
                .help("Automatic: the built-in keyboard's own keycaps, else the input source you type with")
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            }
            GridRow(alignment: .top) {
                Text("Shows up").foregroundStyle(.secondary)
                SpotPicker(spot: deck.spot)
                Text("From the edge").foregroundStyle(.secondary)
                HStack {
                    Slider(value: Binding { deck.wrappedValue.margin ?? 16 } set: { deck.wrappedValue.margin = $0 }, in: 0...120, step: 4)
                        .frame(width: 120)
                    Text("\(Int(deck.wrappedValue.margin ?? 16)) pt").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    private func map(_ layout: Layout, unit: CGFloat) -> some View {
        let settings = store.config.deck(id)
        return VStack(alignment: .leading, spacing: 6) {
            DeckView(layout: layout, actions: store.config.actions(in: layout, level: levelID), unit: unit,
                     look: settings.look ?? store.config.look, appearance: settings.appearance ?? store.config.appearance,
                     system: system, extensions: store.extensions,
                     dimmed: Set(settings.hidden.map { $0.lowercased() }), levels: store.config.levels,
                     selected: selected, also: group, onTap: tap,
                     snap: snap, onMove: store.isOwn(id) ? { move($0, to: $1) } : nil,
                     onResize: store.isOwn(id) ? { resize($0, to: $1) } : nil,
                     onDrop: drop)
            Text((store.isOwn(id) ? "Click a key to edit it. Drag it to move it, or its corner to resize it."
                  : "Click a key to edit it. Hidden keys are faded here; on the deck, the plate closes up around them.")
                 + " ⌘-click more keys to change their look together.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func editor(_ layout: Layout) -> some View {
        if let i = selected, !group.isEmpty {
            setEditor(layout, [i] + group.sorted())
        } else if let i = selected, layout.placed.indices.contains(i) {
            let key = layout.placed[i].key
            VStack(spacing: 12) {
                if store.isOwn(id) {
                    KeyPlacement(placed: placedBinding(i), legend: key.label,
                                 taken: Set(layout.placed.indices.filter { $0 != i }.compactMap { layout.placed[$0].key.code })) {
                        removeKey(i)
                    }
                    .id(i) // another key, another recorder: an armed one never rebinds the key picked before
                }
                if key.isAssignable, let label = key.label?.lowercased() {
                    // Hiding takes a key off the deck on every level, so only Main offers it.
                    KeyEditor(label: label, action: keyBinding(label), hidden: levelID == nil ? hiddenBinding(label) : nil,
                              extensions: store.extensions.values.sorted { $0.name < $1.name }, levels: store.config.levels,
                              deckLook: store.config.deck(id).look ?? store.config.look)
                } else if !store.isOwn(id) {
                    Text("Esc closes the deck, and modifier keys never arrive as presses, so this key can't have an action.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        } else {
            Text("Click a key to give it an action and a look.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: The palette: drag an action onto a key, or between keys of your own deck for a new one

    private var palette: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text(store.isOwn(id) ? "Drag onto a key, or between keys for a new one:" : "Drag onto a key:").foregroundStyle(.secondary)
                ForEach(paletteItems, id: \.id) { item in
                    Label(item.title, systemImage: item.symbol)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: Capsule())
                        .draggable(item.id)
                }
            }
        }
    }

    private var paletteItems: [(id: String, title: String, symbol: String)] {
        let symbols: [KeyAction.Kind: String] = [.open: "arrow.up.forward.app", .volumeUp: "speaker.wave.3.fill", .volumeDown: "speaker.wave.1.fill",
                                                 .mute: "speaker.slash.fill", .input: "globe", .shell: "terminal", .text: "face.smiling"]
        let kinds: [KeyAction.Kind] = [.open, .volumeUp, .volumeDown, .mute, .input, .shell, .text]
        return kinds.map { ($0.rawValue, $0.title, symbols[$0] ?? "square") }
            + store.config.levels.map { ("level:\($0.id)", "Open \($0.name)", "square.stack.3d.up") }
            + (levelID == nil ? [] : [("back", "Back", "arrow.left")])
            + store.extensions.values.sorted { $0.name < $1.name }.flatMap { ext in
                ext.actions.map { ("extension:\(ext.id)/\($0.id)", $0.name, $0.symbol ?? "puzzlepiece.extension") }
            }
    }

    /// On a key: that key gets the action, keeping its color and look. Between keys of your own deck: a new key there.
    private func drop(_ index: Int?, at point: CGPoint, _ item: String) {
        let kind: KeyAction?
        if item.hasPrefix("extension:") {
            kind = KeyAction(action: .ext, target: String(item.dropFirst("extension:".count)))
        } else if item.hasPrefix("level:") {
            kind = KeyAction(action: .level, target: String(item.dropFirst("level:".count)))
        } else {
            kind = KeyAction.Kind(rawValue: item).map { KeyAction(action: $0) }
        }
        guard var action = kind, var file = store.layouts[id] else { return }
        if index == nil {
            guard store.isOwn(id), let key = file.nextFreeKey() else { return NSSound.beep() }
            file.placed.append(PlacedKey(key: key, x: point.x, y: point.y))
            store.saveLayout(file, id: id)
        }
        let i = index ?? file.placed.count - 1
        let shown = DeckLabels.layout(file, settings: store.config.deck(id))
        guard shown.placed.indices.contains(i), shown.placed[i].key.isAssignable, let label = shown.placed[i].key.label?.lowercased() else {
            return NSSound.beep()
        }
        let binding = keyBinding(label)
        action.color = binding.wrappedValue?.color
        action.look = binding.wrappedValue?.look
        binding.wrappedValue = action
        selected = i // the editor shows what's left to fill in, like the app to open
        group = []
    }

    /// A click selects one key; ⌘- or ⇧-click adds a key to the set, or takes it out.
    private func tap(_ i: Int) {
        let flags = NSEvent.modifierFlags
        guard flags.contains(.command) || flags.contains(.shift), let current = selected else {
            selected = i
            group = []
            return
        }
        var keys = group.union([current])
        if keys.contains(i) { keys.remove(i) } else { keys.insert(i) }
        selected = keys.contains(i) ? i : keys.sorted().first
        group = keys.subtracting(selected.map { [$0] } ?? [])
    }

    /// The look of several keys at once. Look and color live with a key's action, so keys without one keep the deck's.
    private func setEditor(_ layout: Layout, _ indices: [Int]) -> some View {
        let labels = indices.compactMap { i in
            layout.placed.indices.contains(i) && layout.placed[i].key.isAssignable ? layout.placed[i].key.label?.lowercased() : nil
        }
        let keys = labels.map(keyBinding).filter { $0.wrappedValue != nil }
        func shared<T: Equatable>(_ value: (KeyAction) -> T?) -> T? {
            let values = keys.map { $0.wrappedValue.flatMap(value) }
            return values.allSatisfy { $0 == values.first } ? values.first ?? nil : nil
        }
        return Form {
            Section("\(labels.count) keys: " + labels.map { $0.uppercased() }.joined(separator: " ")) {
                Picker("Look", selection: Binding { shared(\.look) } set: { look in keys.forEach { $0.wrappedValue?.look = look } }) {
                    Text("Same as the deck (\((store.config.deck(id).look ?? store.config.look).title))").tag(Look?.none)
                    ForEach(Look.allCases, id: \.self) { Text($0.title).tag(Look?.some($0)) }
                }
                ColorRow(hex: Binding { shared(\.color) } set: { hex in keys.forEach { $0.wrappedValue?.color = hex } })
                Text(keys.count < labels.count ? "Keys without an action keep the deck's look. ⌘-click a key to add it to the set or take it out."
                     : "⌘-click a key to add it to the set or take it out.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Your own decks: name, keys, places

    private var header: some View {
        Text(store.name(id)).font(.title2.bold())
    }

    @ViewBuilder private func keysBar(_ file: Layout) -> some View {
        HStack(spacing: 10) {
            if store.isOwn(id) {
                TextField("Name", text: Binding { store.name(id) } set: { name in
                    guard var layout = store.layouts[id] else { return }
                    layout.name = name
                    store.saveLayout(layout, id: id)
                })
                .frame(width: 180)
                Button("Add Key", systemImage: "plus") { addKey() }
                Text("Snap").foregroundStyle(.secondary)
                Picker("Snap", selection: $snap) {
                    Text("Grid").tag(1.0)
                    Text("¼ key").tag(0.25)
                    Text("Free").tag(0.0)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("Export…", action: export)
                Button("Delete Deck", role: .destructive) {
                    store.removeDeck(id)
                    open(nil)
                }
            } else {
                Text("KeyCrate ships this deck. Copy it to move, resize, add or remove keys.").foregroundStyle(.secondary)
                Button("Copy Deck") { copyDeck(file) }
                Button("Export…", action: export)
            }
        }
    }

    /// The layout as a file, for sharing: New Deck → Import a File reads it back.
    private func export() {
        guard let layout = store.layouts[id] else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(id).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(layout).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func placedBinding(_ i: Int) -> Binding<PlacedKey> {
        Binding {
            store.layouts[id].flatMap { $0.placed.indices.contains(i) ? $0.placed[i] : nil } ?? PlacedKey(key: Key(), x: 0, y: 0)
        } set: { placed in
            guard var layout = store.layouts[id], layout.placed.indices.contains(i) else { return }
            layout.placed[i] = placed
            store.saveLayout(layout, id: id)
        }
    }

    private func move(_ i: Int, to point: CGPoint) {
        guard var layout = store.layouts[id], layout.placed.indices.contains(i) else { return }
        layout.placed[i].x = point.x
        layout.placed[i].y = point.y
        store.saveLayout(layout.normalized(), id: id)
        selected = i
    }

    private func resize(_ i: Int, to size: CGSize) {
        guard var layout = store.layouts[id], layout.placed.indices.contains(i) else { return }
        layout.placed[i].key.width = size.width == 1 ? nil : size.width
        layout.placed[i].key.height = size.height == 1 ? nil : size.height
        store.saveLayout(layout, id: id)
    }

    /// A new key at the end of the top row, pressed with the next free key.
    private func addKey() {
        guard var layout = store.layouts[id] else { return }
        let top = layout.placed.map(\.y).min() ?? 0
        let end = layout.placed.filter { $0.y == top }.map { $0.x + $0.w }.max() ?? 0
        layout.placed.append(PlacedKey(key: layout.nextFreeKey() ?? Key(), x: end, y: top))
        store.saveLayout(layout, id: id)
        selected = layout.placed.count - 1
    }

    private func removeKey(_ i: Int) {
        guard var layout = store.layouts[id], layout.placed.indices.contains(i) else { return }
        layout.placed.remove(at: i)
        store.saveLayout(layout.normalized(), id: id)
        selected = nil
        group = []
    }

    /// Yours to change: same keys and settings, saved as a free layout.
    private func copyDeck(_ file: Layout) {
        var copy = file
        copy.name = "My " + file.name
        copy.type = nil
        copy.author = nil
        let new = store.addDeck(copy.normalized())
        store.config.decks[new] = store.config.decks[id]
        open(new)
    }

    /// The key on the level being edited.
    private func keyBinding(_ label: String) -> Binding<KeyAction?> {
        guard let i = levelIndex else { return $store.config.keys[label] }
        return Binding { store.config.levels[i].keys[label] } set: { store.config.levels[i].keys[label] = $0 }
    }

    private var levelIndex: Int? { levelID.flatMap { id in store.config.levels.firstIndex { $0.id == id } } }

    /// Main and every level: pick one to edit its keys; a level also has a name, a symbol and its own shortcut.
    @ViewBuilder private var levelBar: some View {
        HStack(spacing: 8) {
            Picker("Level", selection: $levelID) {
                Text("Main").tag(String?.none)
                ForEach(store.config.levels) { level in
                    Text([level.symbol, level.name].compactMap { $0 }.joined(separator: " ")).tag(String?.some(level.id))
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Button("Add Level") {
                var n = store.config.levels.count + 2
                while store.config.levels.contains(where: { $0.id == "level-\(n)" }) { n += 1 } // ids stay unique after a removal
                let level = Level(id: "level-\(n)", name: "Level \(n)", symbol: "star")
                store.config.levels.append(level)
                levelID = level.id
            }
        }
        if let i = levelIndex {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Name", text: $store.config.levels[i].name).labelsHidden().frame(width: 160)
                    Text("Emoji or symbol").foregroundStyle(.secondary)
                    TextField("Symbol", text: Binding { store.config.levels[i].symbol ?? "" } set: { store.config.levels[i].symbol = $0.isEmpty ? nil : $0 })
                        .labelsHidden().frame(width: 120)
                }
                GridRow {
                    Text("Opens directly with").foregroundStyle(.secondary)
                    HStack {
                        HotkeyRecorder(hotkey: Binding { store.config.levels[i].hotkey ?? "" } set: { store.config.levels[i].hotkey = $0.isEmpty ? nil : $0 },
                                       layout: store.layouts[store.config.keyboard], changed: hotkeyChanged) // as it gets registered
                            .id(store.config.levels[i].id) // a new level gets a new recorder
                        if store.config.levels[i].hotkey != nil {
                            Button("Clear") { store.config.levels[i].hotkey = nil; hotkeyChanged() }
                        }
                    }
                    Text("Keys without an action").foregroundStyle(.secondary)
                    Picker("Keys without an action", selection: Binding { store.config.levels[i].fallThrough == true } set: { store.config.levels[i].fallThrough = $0 ? true : nil }) {
                        Text("Do nothing").tag(false)
                        Text("Use Main's").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            Button("Remove Level", role: .destructive) {
                let removed = store.config.levels.remove(at: i)
                // No key opens it any more, on Main or another level, and its shortcut goes too.
                for (label, action) in store.config.keys where action.action == .level && action.target == removed.id { store.config.keys[label] = nil }
                for l in store.config.levels.indices {
                    for (label, action) in store.config.levels[l].keys where action.action == .level && action.target == removed.id {
                        store.config.levels[l].keys[label] = nil
                    }
                }
                levelID = nil
                hotkeyChanged()
            }
            .controlSize(.small)
        }
    }

    private func hiddenBinding(_ label: String) -> Binding<Bool> {
        Binding {
            store.config.deck(id).hidden.contains { $0.lowercased() == label }
        } set: { hide in
            var settings = store.config.deck(id)
            settings.hidden.removeAll { $0.lowercased() == label }
            if hide { settings.hidden.append(label) }
            store.config.decks[id] = settings
        }
    }
}

/// Nine spots on the screen, or next to the mouse pointer.
private struct SpotPicker: View {
    @Binding var spot: Spot?
    private let grid: [[Spot]] = [[.topLeft, .top, .topRight], [.left, .center, .right], [.bottomLeft, .bottom, .bottomRight]]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 4) {
                ForEach(grid, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(row, id: \.self) { place in
                            let on = (spot ?? .center) == place
                            Button { spot = place == .center ? nil : place } label: {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(on ? Color.accentColor : Color.secondary.opacity(0.25))
                                    .frame(width: 22, height: 14)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(place.title)
                            .help(place.title)
                        }
                    }
                }
            }
            .padding(6)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            Toggle("At the mouse pointer", isOn: Binding { spot == .mouse } set: { spot = $0 ? .mouse : nil })
                .toggleStyle(.checkbox)
        }
    }
}

/// Everything about one key: what it does and how it looks.
private struct KeyEditor: View {
    let label: String
    @Binding var action: KeyAction?
    var hidden: Binding<Bool>?
    let extensions: [Extension]
    var levels: [Level] = []
    let deckLook: Look

    var body: some View {
        Form {
            Section("Key \(label.uppercased())") {
                Picker("Action", selection: choice) {
                    Text("None").tag(String?.none)
                    ForEach(KeyAction.Kind.allCases.filter { $0 != .ext }, id: \.self) { Text($0.title).tag(String?.some($0.rawValue)) }
                    ForEach(extensions, id: \.id) { ext in
                        Section(ext.name) {
                            ForEach(ext.actions, id: \.id) { Text($0.name).tag(String?.some("extension:\(ext.id)/\($0.id)")) }
                        }
                    }
                }
                switch action?.action {
                case .open:
                    LabeledContent("Open") {
                        HStack {
                            TextField("Target", text: text(\.target), prompt: Text("App, file or URL")).labelsHidden()
                            Button("Choose…", action: choose)
                        }
                    }
                case .input:
                    Picker("Layout", selection: text(\.target)) {
                        Text("Next layout").tag("")
                        ForEach(Input.enabled(), id: \.id) { Text($0.name).tag($0.id) }
                    }
                case .shell:
                    TextField("Command", text: text(\.target), prompt: Text("shortcuts run \"My Shortcut\""))
                case .ext:
                    ForEach(extensionSettings, id: \.key) { TextField($0.title, text: setting($0.key)) }
                case .level:
                    Picker("Level", selection: text(\.target)) {
                        Text("Choose…").tag("")
                        ForEach(levels) { Text([$0.symbol, $0.name].compactMap { $0 }.joined(separator: " ")).tag($0.id) }
                    }
                case .text:
                    LabeledContent("Text") {
                        HStack {
                            TextField("Text", text: text(\.target), prompt: Text("An emoji or any text")).labelsHidden()
                            Button("Emoji…") { NSApp.orderFrontCharacterPalette(nil) }
                        }
                    }
                    Text("KeyCrate types it into the app in front. macOS asks once for Accessibility access; until then, it goes to the clipboard.")
                        .font(.caption).foregroundStyle(.secondary)
                default:
                    EmptyView()
                }
                if action == nil, let hidden {
                    Toggle("Hide this key", isOn: hidden)
                }
            }
            if action != nil {
                Section("Look") {
                    Picker("Icon", selection: icon) {
                        if opensApp { Text("App icon").tag(KeyIcon.app) }
                        Text("Symbol").tag(KeyIcon.symbol)
                        Text("Image").tag(KeyIcon.image)
                    }
                    .pickerStyle(.segmented)
                    switch icon.wrappedValue {
                    case .symbol:
                        TextField("Symbol", text: text(\.symbol), prompt: Text("Automatic, or an SF Symbol name"))
                    case .image:
                        LabeledContent("Image") {
                            HStack {
                                Text(action?.image.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "None").foregroundStyle(.secondary)
                                Button("Choose…", action: chooseImage)
                            }
                        }
                    case .app:
                        EmptyView()
                    }
                    ColorRow(hex: Binding { action?.color } set: { action?.color = $0 })
                    TextField("Title", text: text(\.title), prompt: Text("Automatic"))
                    Picker("Look", selection: Binding { action?.look } set: { action?.look = $0 }) {
                        Text("Same as the deck (\(deckLook.title))").tag(Look?.none)
                        ForEach(Look.allCases, id: \.self) { Text($0.title).tag(Look?.some($0)) }
                    }
                    Toggle("Show the title", isOn: flag(\.showTitle, default: icon.wrappedValue != .app))
                    Toggle("Show the letter", isOn: flag(\.showLetter, default: true))
                }
                Section {
                    Button("Remove action", role: .destructive) { action = nil }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var opensApp: Bool {
        guard action?.action == .open, let target = action?.target, let url = Actions.url(for: target) else { return false }
        return url.isFileURL
    }

    /// What the key shows; open-app keys default to the app's own icon.
    private var icon: Binding<KeyIcon> {
        Binding {
            action?.icon ?? (opensApp ? .app : .symbol)
        } set: { action?.icon = $0 }
    }

    /// Built-in kinds by raw value; extension actions as "extension:<id>/<action>". A new kind keeps the key's look.
    private var choice: Binding<String?> {
        Binding {
            guard let action else { return nil }
            return action.action == .ext ? "extension:\(action.target ?? "")" : action.action.rawValue
        } set: { tag in
            var new: KeyAction?
            if let tag, tag.hasPrefix("extension:") {
                new = KeyAction(action: .ext, target: String(tag.dropFirst("extension:".count)))
            } else {
                new = tag.flatMap(KeyAction.Kind.init(rawValue:)).map { KeyAction(action: $0) }
            }
            new?.color = action?.color
            new?.look = action?.look
            action = new
        }
    }

    private var extensionSettings: [Extension.Setting] {
        guard let ref = action?.extensionRef else { return [] }
        return extensions.first { $0.id == ref.id }?.action(ref.action)?.settings ?? []
    }

    private func setting(_ key: String) -> Binding<String> {
        Binding { action?.settings?[key] ?? "" } set: { action?.settings = (action?.settings ?? [:]).merging([key: $0]) { $1 }.filter { !$0.value.isEmpty } }
    }

    private func text(_ field: WritableKeyPath<KeyAction, String?>) -> Binding<String> {
        Binding { action?[keyPath: field] ?? "" } set: { action?[keyPath: field] = $0.isEmpty ? nil : $0 }
    }

    /// A switch that stores nothing while it shows its default.
    private func flag(_ field: WritableKeyPath<KeyAction, Bool?>, default value: Bool) -> Binding<Bool> {
        Binding { action?[keyPath: field] ?? value } set: { action?[keyPath: field] = $0 == value ? nil : $0 }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { action?.target = url.path }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { action?.image = url.path }
    }
}

/// Fifteen colors that work with white text and on both plates, plus any color you like.
private struct ColorRow: View {
    @Binding var hex: String?
    static let presets: [(name: String, hex: String)] = [
        ("White", "#F2F2F7"), ("Graphite", "#2C2D33"), ("Gray", "#636366"), ("Red", "#C8352E"), ("Orange", "#B44D00"),
        ("Yellow", "#F5C400"), ("Green", "#1E7F3B"), ("Mint", "#0E7C66"), ("Teal", "#0A6E8A"), ("Blue", "#005BB5"),
        ("Navy", "#1F3A6B"), ("Indigo", "#4B3FD6"), ("Purple", "#7B3FC4"), ("Pink", "#B0125B"), ("Brown", "#7A5230"),
    ]

    var body: some View {
        LabeledContent("Color") {
            VStack(alignment: .trailing, spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 7), count: 8), spacing: 7) {
                    ForEach(Self.presets, id: \.hex) { preset in
                        Button { hex = preset.hex } label: {
                            Circle()
                                .fill(Color(hex: preset.hex)!)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.15)))
                                .overlay { if hex == preset.hex { Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3) } }
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                        .help(preset.name)
                    }
                }
                HStack {
                    ColorPicker("Any color", selection: any, supportsOpacity: false).controlSize(.small)
                    Button("Automatic") { hex = nil }.disabled(hex == nil).controlSize(.small)
                }
            }
        }
    }

    private var any: Binding<Color> {
        Binding {
            hex.flatMap(Color.init(hex:)) ?? .gray
        } set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        }
    }
}

extension Look {
    var title: String {
        switch self {
        case .keycap: "Keycap"
        case .tile: "Tile"
        case .glass: "Glass"
        }
    }
}

extension Spot {
    var title: String {
        switch self {
        case .topLeft: "Top left"
        case .top: "Top"
        case .topRight: "Top right"
        case .left: "Left"
        case .center: "Middle"
        case .right: "Right"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom"
        case .bottomRight: "Bottom right"
        case .mouse: "At the mouse pointer"
        }
    }
}

extension KeyAction.Kind {
    var title: String {
        switch self {
        case .open: "Open app, file or URL"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .mute: "Mute"
        case .input: "Switch keyboard layout"
        case .shell: "Run shell command"
        case .ext: "Extension"
        case .level: "Open a level"
        case .back: "Back to the main level"
        case .text: "Type text or emoji"
        }
    }
}

/// Where a key of your own deck sits, how big it is, and which key presses it. In key units.
private struct KeyPlacement: View {
    @Binding var placed: PlacedKey
    let legend: String?      // as the deck shows it, in your keyboard's language
    let taken: Set<Int>      // keys the deck's other keys are pressed with
    let remove: () -> Void

    var body: some View {
        Form {
            Section("Place and size, in keys") {
                LabeledContent("Key to press") { TriggerRecorder(key: $placed.key, legend: legend, taken: taken) }
                number("X", $placed.x)
                number("Y", $placed.y)
                number("Width", Binding { placed.w } set: { placed.key.width = $0 == 1 ? nil : max(0.25, $0) }, min: 0.25)
                number("Height", Binding { placed.h } set: { placed.key.height = $0 == 1 ? nil : max(0.25, $0) }, min: 0.25)
                Toggle("Second part", isOn: Binding { placed.key.w2 != nil } set: { on in
                    placed.key.x2 = on ? -0.25 : nil
                    placed.key.y2 = on ? 0 : nil
                    placed.key.w2 = on ? placed.w + 0.25 : nil
                    placed.key.h2 = on ? 1 : nil
                })
                if placed.key.w2 != nil {
                    number("Part X", Binding { placed.key.x2 ?? 0 } set: { placed.key.x2 = $0 })
                    number("Part Y", Binding { placed.key.y2 ?? 0 } set: { placed.key.y2 = $0 })
                    number("Part width", Binding { placed.key.w2 ?? 1 } set: { placed.key.w2 = max(0.25, $0) }, min: 0.25)
                    number("Part height", Binding { placed.key.h2 ?? 1 } set: { placed.key.h2 = max(0.25, $0) }, min: 0.25)
                }
                Text("Half steps make the MacBook's small arrows. A second part makes an L-shaped Enter.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Remove key", role: .destructive, action: remove)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func number(_ title: String, _ value: Binding<Double>, min: Double = -40) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().multilineTextAlignment(.trailing).frame(width: 56)
                Stepper(title, value: value, in: min...40, step: 0.25).labelsHidden()
            }
        }
    }
}

/// Click, then press the key that should press this one. Esc cancels.
private struct TriggerRecorder: View {
    @Binding var key: Key
    let legend: String?
    let taken: Set<Int>
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? (legend ?? "None").uppercased() : "Press a key…") { monitor == nil ? start() : stop() }
            .frame(minWidth: 90)
            .onDisappear { if monitor != nil { stop() } }
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = Int(event.keyCode)
            if code == 53 { stop(); return nil }
            // One key per key, and Esc and modifiers can't press anything.
            guard !taken.contains(code), let label = KeyLabels.labels(keyboard: .ansi)[code] ?? event.charactersIgnoringModifiers, !label.isEmpty else {
                NSSound.beep()
                return nil
            }
            key.code = code
            key.label = label.uppercased()
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
