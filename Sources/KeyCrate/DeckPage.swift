import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One deck, the way a keyboard configurator shows one: the deck big in the middle, and under it a panel with the actions
/// and the selected key. The panel keeps its height whatever you pick, so the deck never moves.
struct DeckPage: View {
    @Bindable var store: Store
    let id: String
    let preview: (String?) -> Void           // a real 9 × 4 deck as this deck has it, on screen for a few seconds
    var hotkeyChanged: () -> Void = {}
    var open: (String?) -> Void = { _ in }   // show another deck; nil = the one your keyboard shows
    var newDeck: () -> Void = {}
    @State private var tab = Tab.launch
    @State private var selected: Int?        // the key being edited: its index in the layout
    @State private var group: Set<Int> = []  // more keys, ⌘- or ⇧-clicked: their look changes together
    @State private var snap = 0.25
    @State private var levelID: String?      // the level being edited; nil = the main one
    @State private var deckSettings = false  // the deck's look and where it shows up, in a popover
    @State private var levelSettings = false // the level's name and shortcut, in a popover
    @State private var removingLevel = false // asks first: a level's keys go with it

    enum Tab: String, CaseIterable {
        case keys, layout

        /// dev: `--tab layout` opens deck pages on that tab
        static var launch: Tab {
            let args = CommandLine.arguments
            return args.firstIndex(of: "--tab").flatMap { args.dropFirst($0 + 1).first }.flatMap(Tab.init(rawValue:)) ?? .keys
        }
    }

    var body: some View {
        if let file = store.layouts[id] {
            let layout = DeckLabels.layout(file, settings: store.config.deck(id))
            GeometryReader { geo in
                let wide = geo.size.width >= 860
                VStack(spacing: 0) {
                    canvas(layout)
                    Divider()
                    HStack(spacing: 0) {
                        Group {
                            if tab == .keys { library(layout) } else { layoutTools(file) }
                        }
                        .frame(width: 250)
                        Divider()
                        Group {
                            if tab == .keys { editor(layout, wide: wide) } else { placement(layout, wide: wide) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: min(340, max(250, geo.size.height * 0.42)))
                }
            }
            .toolbar { toolbar(file) }
            .onAppear {
                // dev: `--level level-2` opens the deck page on that level
                if let i = CommandLine.arguments.firstIndex(of: "--level") { levelID = CommandLine.arguments.dropFirst(i + 1).first }
                // dev: `--select c` opens the deck page with C selected, `--select q,w,e` with a set of keys
                if let i = CommandLine.arguments.firstIndex(of: "--select"), let legends = CommandLine.arguments.dropFirst(i + 1).first?.lowercased() {
                    let found = legends.split(separator: ",").compactMap { legend in layout.placed.firstIndex { $0.key.label?.lowercased() == String(legend) } }
                    selected = found.first
                    group = Set(found.dropFirst())
                }
                // dev: `--popover deck` or `--popover level` opens that popover, once the toolbar is up
                if let i = CommandLine.arguments.firstIndex(of: "--popover"), let which = CommandLine.arguments.dropFirst(i + 1).first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { deckSettings = which == "deck"; levelSettings = which == "level" }
                }
            }
            .confirmationDialog("Remove the level \u{201C}\(levelIndex.map { store.config.levels[$0].name } ?? "")\u{201D}?", isPresented: $removingLevel) {
                Button("Remove Level", role: .destructive, action: removeLevel)
            } message: {
                Text("Its keys go with it, and keys that open it lose that action.")
            }
            .onChange(of: id) { selected = nil; group = [] }
            .onChange(of: tab) { group = [] } // sets are for looks, on Keys
        }
    }

    /// The deck to edit on the left, its levels in the middle, and on the right what you edit and the deck's own settings.
    @ToolbarContentBuilder private func toolbar(_ file: Layout) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) { deckMenu(file) }
        ToolbarItem(placement: .principal) { // always something here, or the items on the right slide over to the left
            if tab == .keys { levelBar } else { layoutBar(file) }
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("Edit", selection: $tab) {
                Text("Keys").tag(Tab.keys)
                Text("Layout").tag(Tab.layout)
            }
            .pickerStyle(.segmented)
            .help("Keys: what each key does and how it looks. Layout: which keys there are, and where.")
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Deck Settings", systemImage: "slider.horizontal.3") { deckSettings.toggle() }
                .help("How this deck looks, and where it shows up")
                .popover(isPresented: $deckSettings, arrowEdge: .bottom) { general.frame(width: 420) }
        }
    }

    /// Every deck, and what you can do with this one.
    private func deckMenu(_ file: Layout) -> some View {
        Menu {
            Picker("Deck", selection: Binding { id } set: { open($0) }) {
                ForEach(store.deckIDs, id: \.self) { deck in
                    Label(store.name(deck), systemImage: store.symbol(deck)).tag(deck)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Deck…", systemImage: "plus", action: newDeck)
            Button("Copy Deck", systemImage: "plus.square.on.square") { copyDeck(file) }
            Button("Export…", systemImage: "square.and.arrow.up", action: export)
            if store.isOwn(id) {
                Divider()
                Button("Move Deck to Trash", systemImage: "trash", role: .destructive) { // its layout file: you can get it back from there
                    store.removeDeck(id)
                    open(nil)
                }
            }
        } label: {
            Label(store.name(id), systemImage: store.symbol(id)).labelStyle(.titleAndIcon)
        }
        .help("Pick a deck to edit")
    }

    private var deck: Binding<DeckSettings> {
        Binding { store.config.deck(id) } set: { store.config.decks[id] = $0 }
    }

    /// How the deck looks and where it shows up. Your own deck also has its name here.
    private var general: some View {
        grouped {
            if store.isOwn(id) {
                Section {
                    TextField("Name", text: Binding { store.name(id) } set: { name in
                        guard var layout = store.layouts[id] else { return }
                        layout.name = name
                        store.saveLayout(layout, id: id)
                    })
                }
            }
            Section {
                Picker("Look", selection: deck.look.then { preview(id) }) {
                    Text("Like General (\(store.config.look.title))").tag(Look?.none)
                    ForEach(Look.allCases, id: \.self) { Text($0.title).tag(Look?.some($0)) }
                }
                GlassNote(look: deck.wrappedValue.look ?? store.config.look)
                Picker("Appearance", selection: deck.appearance.then { preview(id) }) {
                    Text("Like General").tag(Appearance?.none)
                    Text("Dark").tag(Appearance?.some(.dark))
                    Text("Light").tag(Appearance?.some(.light))
                    Text("Like macOS").tag(Appearance?.some(.system))
                }
                LabeledContent("Preview") { Button("Show on Screen") { preview(id) } }
                Picker("Key labels", selection: deck.labels) {
                    Text("Automatic").tag(String?.none)
                    ForEach(Input.enabled(), id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                }
                .help("Automatic: the built-in keyboard's own keycaps, else the input source you type with")
            }
            Section {
                LabeledContent("Shows up") { SpotPicker(spot: deck.spot) }
                LabeledContent("From the edge") {
                    HStack {
                        Slider(value: Binding { deck.wrappedValue.margin ?? 16 } set: { deck.wrappedValue.margin = $0 }, in: 0...120, step: 4)
                            .frame(width: 160)
                        Text("\(Int(deck.wrappedValue.margin ?? 16)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// The deck as big as fits, in the middle. A click next to it selects nothing.
    private func canvas(_ layout: Layout) -> some View {
        GeometryReader { geo in
            ZStack {
                Rectangle().fill(.quaternary.opacity(0.35))
                    .onTapGesture { selected = nil; group = [] }
                map(layout, fitting: CGSize(width: geo.size.width - 48, height: geo.size.height - 36), editing: tab == .layout)
            }
        }
    }

    /// The deck as big as it fits, up to a bit over its real size. On Layout, your own deck's keys move and resize.
    private func map(_ layout: Layout, fitting size: CGSize, editing: Bool) -> some View {
        let settings = store.config.deck(id)
        let own = editing && store.isOwn(id)
        // Your own deck gets a key of room on each side, to drop or drag keys past its edge.
        let room = store.isOwn(id) ? 2.0 : 0
        let across = (layout.placed.map { $0.x + $0.w }.max() ?? 1) - (layout.placed.map(\.x).min() ?? 0) + room
        let down = (layout.placed.map { $0.y + $0.h }.max() ?? 1) - (layout.placed.map(\.y).min() ?? 0) + room
        let unit = max(16, min(64, size.width / (across * 1.111 + 1.44), size.height / (down * 1.111 + 1.44))) // about 1.11 key per unit, plus the plate
        let movable = layout.placed.indices.filter { // what a level uses from Main stays there
            layout.placed[$0].key.isAssignable && layout.placed[$0].key.label.flatMap { keyBinding($0.lowercased()).wrappedValue } != nil
        }
        return DeckView(layout: layout, actions: store.config.actions(in: layout, level: editing ? nil : levelID), unit: unit,
                        look: settings.look ?? store.config.look, appearance: settings.appearance ?? store.config.appearance,
                        extensions: store.extensions, live: store.faces,
                        dimmed: Set(settings.hidden.map { $0.lowercased() }), levels: store.config.levels,
                        selected: selected, also: editing ? [] : group, onTap: editing ? { selected = $0; group = [] } : tap,
                        snap: snap, onMove: own ? { move($0, to: $1) } : nil,
                        onResize: own ? { resize($0, to: $1) } : nil,
                        onDrop: editing ? nil : drop, movable: editing ? [] : Set(movable),
                        onSwap: editing ? nil : { swap($0, $1, in: layout) }, room: store.isOwn(id))
    }

    /// The selected key's action and look, or the look of a ⌘-clicked set.
    @ViewBuilder private func editor(_ layout: Layout, wide: Bool) -> some View {
        if let i = selected, !group.isEmpty {
            setEditor(layout, [i] + group.sorted())
        } else if let i = selected, layout.placed.indices.contains(i) {
            let key = layout.placed[i].key
            if key.isAssignable, let label = key.label?.lowercased() {
                KeyEditor(label: label, action: keyBinding(label), face: keyBinding(label).wrappedValue?.face.flatMap { store.faces[$0] },
                          extensions: store.extensions.values.sorted { $0.name < $1.name }, levels: store.config.levels,
                          deckLook: store.config.deck(id).look ?? store.config.look, wide: wide)
            } else {
                note(key.code == nil ? "Pick the key that presses this one on Layout, then give it an action."
                     : "Esc closes the deck, and modifier keys never arrive as presses, so this key can't have an action.")
            }
        } else {
            note("Click a key to give it an action and a look, or drag an action from the left onto any key. ⌘-click more keys to change their look together.")
        }
    }

    /// Where the selected key of your own deck sits, or whether a key of a shipped deck shows.
    @ViewBuilder private func placement(_ layout: Layout, wide: Bool) -> some View {
        if let i = selected, layout.placed.indices.contains(i) {
            let key = layout.placed[i].key
            if store.isOwn(id) {
                KeyPlacement(placed: placedBinding(i), legend: key.label,
                             taken: Set(layout.placed.indices.filter { $0 != i }.compactMap { layout.placed[$0].key.code }),
                             hidden: hideBinding(key), wide: wide) {
                    removeKey(i)
                }
                .id(i) // another key, another recorder: an armed one never rebinds the key picked before
            } else if let hidden = hideBinding(key) {
                panel {
                    Section("Key \((key.label ?? "").uppercased())") { Toggle("Hide this key", isOn: hidden) }
                }
            } else {
                note("This key has an action, so it stays on the deck. Remove its action on Keys to hide it.")
            }
        } else {
            note(store.isOwn(id) ? "Click a key to place it exactly, or to pick the key that presses it." : "Click a key to hide it, or to bring a hidden one back.")
        }
    }

    private func note(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "cursorarrow.click.2").font(.system(size: 26)).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Hiding takes a key off the deck, on every level. A key with an action on Main stays, so the action stays in reach.
    private func hideBinding(_ key: Key) -> Binding<Bool>? {
        guard let label = key.label?.lowercased() else { return nil }
        let hidden = hiddenBinding(label)
        return hidden.wrappedValue || store.config.keys[label] == nil ? hidden : nil
    }

    // MARK: The actions: click one for the selected key, or drag it onto any key, or between keys of your own deck for a new one

    private func library(_ layout: Layout) -> some View {
        let current = currentItem(layout)
        return ScrollViewReader { proxy in ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(paletteGroups, id: \.title) { section in
                    Text(section.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.top, 10)
                        .padding(.bottom, 3)
                    ForEach(section.items, id: \.id) { item in
                        HStack(spacing: 8) {
                            Tile(symbol: item.symbol, color: item.color, size: 22)
                            Text(item.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(item.id == current ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { assign(item.id) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { assign(item.id) }
                        .draggable(item.id)
                        .help(selected == nil ? "Drag it onto a key" : "Click to put it on the selected key, or drag it onto any key")
                        .id(item.id)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
        // The selected key's action comes into view, on another key or level too. One you click is in view already: no jump.
        .onChange(of: current, initial: true) {
            guard let current else { return }
            DispatchQueue.main.async { proxy.scrollTo(current) } // after layout: on the first pass there's nothing to scroll yet
        }
        }
    }

    private typealias PaletteItem = (id: String, title: String, symbol: String, color: Color)

    /// Extensions' actions first: opening apps and volume are theirs too. Each in its keys' color.
    private var paletteGroups: [(title: String, items: [PaletteItem])] {
        var groups: [(title: String, items: [PaletteItem])] = store.extensions.values.sorted { $0.name < $1.name }.map { ext in
            (title: ext.name, items: ext.actions.map { action -> PaletteItem in
                ("extension:\(ext.id)/\(action.id)", action.name, action.symbol ?? "puzzlepiece.extension", action.color.flatMap(Color.init(hex:)) ?? Self.color(.ext))
            })
        }
        func item(_ kind: KeyAction.Kind, _ symbol: String) -> PaletteItem { (kind.rawValue, kind.title, symbol, Self.color(kind)) }
        groups.append((title: "KeyCrate", items: [item(.goToFolder, "arrow.forward.folder"), item(.shell, "terminal")]))
        var levels: [PaletteItem] = store.config.levels.map { ("level:\($0.id)", "Open \($0.name)", "square.stack.3d.up", Self.color(.level)) }
        if levelID != nil { levels.append(item(.back, "arrow.left")) }
        if !store.config.levels.isEmpty { levels += [item(.nextLevel, "chevron.forward.2"), item(.previousLevel, "chevron.backward.2")] }
        if !levels.isEmpty { groups.append((title: "Levels", items: levels)) }
        return groups
    }

    /// A kind's color on the deck, until you pick your own.
    static func color(_ kind: KeyAction.Kind) -> Color { Color(hex: KeyStyle.defaultColor(KeyAction(action: kind))) ?? .gray }

    /// The selected key's action, as its item in the list.
    private func currentItem(_ layout: Layout) -> String? {
        guard let i = selected, group.isEmpty, layout.placed.indices.contains(i),
              let label = layout.placed[i].key.label?.lowercased(), let action = keyBinding(label).wrappedValue else { return nil }
        switch action.action {
        case .ext: return "extension:\(action.target ?? "")"
        case .level: return "level:\(action.target ?? "")"
        default: return action.action.rawValue
        }
    }

    /// A click on an action: the selected key gets it, like a drop on it.
    private func assign(_ item: String) {
        guard let i = selected, group.isEmpty else { return }
        drop(i, at: .zero, item)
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
        bringBack(label)
        selected = i // the editor shows what's left to fill in, like the app to open
        group = []
    }

    /// One key's action goes to another key, and the one that was there comes back: nothing gets lost.
    private func swap(_ a: Int, _ b: Int, in layout: Layout) {
        guard let from = layout.placed[a].key.label?.lowercased(), let to = layout.placed[b].key.label?.lowercased() else { return }
        let here = keyBinding(from), there = keyBinding(to)
        (here.wrappedValue, there.wrappedValue) = (there.wrappedValue, here.wrappedValue)
        bringBack(from)
        bringBack(to)
        selected = b
        group = []
    }

    /// A hidden key that got an action shows again, or the action would be gone from the deck.
    private func bringBack(_ label: String) {
        let hidden = hiddenBinding(label)
        if hidden.wrappedValue, keyBinding(label).wrappedValue != nil { hidden.wrappedValue = false }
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
        return panel {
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
    }

    // MARK: Layout: copy a shipped deck, or change your own

    /// The toolbar's middle on Layout: add keys and snap them on your own deck; copy a shipped one to do that.
    @ViewBuilder private func layoutBar(_ file: Layout) -> some View {
        if store.isOwn(id) {
            HStack(spacing: 8) {
                Button("Add Key", systemImage: "plus") { addKey() }
                    .labelStyle(.titleAndIcon)
                Picker("Snap", selection: $snap) {
                    Text("Grid").tag(1.0)
                    Text("¼ key").tag(0.25)
                    Text("Free").tag(0.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Dragged keys snap to whole keys, to quarter keys, or nowhere")
            }
        } else {
            Button("Copy Deck", systemImage: "plus.square.on.square") { copyDeck(file) }
                .labelStyle(.titleAndIcon)
                .help("A copy of your own, to move, resize, add or remove keys")
        }
    }

    /// Left of the panel on Layout: what you can do here.
    private func layoutTools(_ file: Layout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.isOwn(id) ? "Your deck" : "KeyCrate ships this deck").font(.headline)
            Text(store.isOwn(id) ? "Drag a key to move it, or its corner to resize it. Add Key and Snap are at the top."
                 : "Hide the keys you don't use. To move, resize, add or remove keys, copy it with Copy Deck at the top.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        copy.name = store.isOwn(id) ? file.name + " Copy" : "My " + file.name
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

    /// Main and every level: pick one to edit its keys. A level's name and shortcut are behind the button next to it.
    private var levelBar: some View {
        HStack(spacing: 6) {
            Picker("Level", selection: $levelID) {
                Text("Main").tag(String?.none)
                ForEach(store.config.levels) { level in
                    Text([level.symbol, level.name].compactMap { $0 }.joined(separator: " ")).tag(String?.some(level.id))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button("Add Level", systemImage: "plus", action: addLevel)
                .labelStyle(.iconOnly)
                .help("Add Level")
            Button("Level Settings", systemImage: "ellipsis") { levelSettings.toggle() }
                .labelStyle(.iconOnly)
                .help(levelIndex == nil ? "Main has no settings of its own" : "This level's name and shortcut")
                .disabled(levelIndex == nil) // stays, so the levels don't shift when you go back to Main
                .popover(isPresented: $levelSettings, arrowEdge: .bottom) { levelForm.frame(width: 400) }
        }
    }

    private func addLevel() {
        var n = store.config.levels.count + 2
        while store.config.levels.contains(where: { $0.id == "level-\(n)" }) { n += 1 } // ids stay unique after a removal
        let level = Level(id: "level-\(n)", name: "Level \(n)")
        store.config.levels.append(level)
        levelID = level.id
    }

    @ViewBuilder private var levelForm: some View {
        if let i = levelIndex {
            grouped {
                Section {
                    TextField("Name", text: $store.config.levels[i].name)
                    LabeledContent("Opens directly with") {
                        HStack {
                            HotkeyRecorder(hotkey: Binding { store.config.levels[i].hotkey ?? "" } set: { store.config.levels[i].hotkey = $0.isEmpty ? nil : $0 },
                                           layout: store.layouts[store.config.keyboard], changed: hotkeyChanged) // as it gets registered
                                .id(store.config.levels[i].id) // a new level gets a new recorder
                            if store.config.levels[i].hotkey != nil {
                                Button("Clear") { store.config.levels[i].hotkey = nil; hotkeyChanged() }
                            }
                        }
                    }
                    Picker("Keys without an action", selection: Binding { store.config.levels[i].fallThrough == true } set: { store.config.levels[i].fallThrough = $0 ? true : nil }) {
                        Text("Do nothing").tag(false)
                        Text("Use Main's").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button("Remove Level…", role: .destructive) {
                        levelSettings = false
                        removingLevel = true
                    }
                }
            }
        }
    }

    private func removeLevel() {
        guard let i = levelIndex else { return }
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

/// Everything about one key: what it does and how it looks. Side by side when the page is wide.
private struct KeyEditor: View {
    let label: String
    @Binding var action: KeyAction?
    var face: Live?               // what its extension shows on it
    let extensions: [Extension]
    var levels: [Level] = []
    let deckLook: Look
    var wide = false

    var body: some View {
        if wide {
            HStack(spacing: 0) {
                panel { keySection }
                panel { lookSection }
            }
        } else {
            panel {
                keySection
                if action != nil { lookSection }
            }
        }
    }

    @ViewBuilder private var keySection: some View {
                Section("Key \(label.uppercased())") {
                    Picker("Action", selection: choice) {
                        Text("None").tag(String?.none)
                        ForEach(extensions, id: \.id) { ext in
                            Section(ext.name) {
                                ForEach(ext.actions, id: \.id) { Text($0.name).tag(String?.some("extension:\(ext.id)/\($0.id)")) }
                            }
                        }
                        Section("KeyCrate") {
                            ForEach([KeyAction.Kind.goToFolder, .shell], id: \.self) { Text($0.title).tag(String?.some($0.rawValue)) }
                        }
                        Section("Levels") {
                            ForEach([KeyAction.Kind.level, .back, .nextLevel, .previousLevel], id: \.self) { Text($0.title).tag(String?.some($0.rawValue)) }
                        }
                    }
                    if action == nil {
                        Text("Or click an action in the list on the left.").font(.caption).foregroundStyle(.secondary)
                    }
                    switch action?.action {
                    case .goToFolder:
                        Text("KeyCrate brings Finder to the front and opens its Go to Folder. macOS asks once for Accessibility access.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .shell:
                        TextField("Command", text: text(\.target), prompt: Text("shortcuts run \"My Shortcut\""))
                    case .ext:
                        ForEach(extensionSettings, id: \.key) { field in
                            switch field.type {
                            case "volume":
                                Picker(field.title, selection: setting(field.key)) {
                                    ForEach(volumes(keeping: action?.settings?[field.key]), id: \.path) { Text($0.name).tag($0.path) }
                                }
                            case "app":
                                LabeledContent(field.title) {
                                    HStack {
                                        TextField(field.title, text: setting(field.key), prompt: Text(field.placeholder ?? "App, file or folder")).labelsHidden()
                                        Button("Choose…") { choose(field.key) }
                                    }
                                }
                            case "emoji":
                                LabeledContent(field.title) {
                                    HStack {
                                        TextField(field.title, text: setting(field.key), prompt: field.placeholder.map { Text($0) }).labelsHidden()
                                        Button("Emoji…") { NSApp.orderFrontCharacterPalette(nil) }
                                    }
                                }
                            case "input":
                                Picker(field.title, selection: setting(field.key)) {
                                    Text("Next layout").tag("")
                                    ForEach(Input.enabled(), id: \.id) { Text($0.name).tag($0.id) }
                                }
                            default:
                                TextField(field.title, text: setting(field.key), prompt: field.placeholder.map { Text($0) })
                            }
                        }
                        if let about = extensionAbout { Text(about).font(.caption).foregroundStyle(.secondary) }
                    case .level:
                        Picker("Level", selection: text(\.target)) {
                            Text("Choose…").tag("")
                            ForEach(levels) { Text([$0.symbol, $0.name].compactMap { $0 }.joined(separator: " ")).tag($0.id) }
                        }
                    default:
                        EmptyView()
                    }
                    if action != nil {
                        TextField("Title", text: text(\.title), prompt: Text("Automatic"))
                        Toggle("Show the title", isOn: flag(\.showTitle, default: icon.wrappedValue != .app))
                        Toggle("Show the letter", isOn: flag(\.showLetter, default: true))
                    }
                }
                if action != nil {
                    Section {
                        Button("Remove action", role: .destructive) { action = nil }
                    }
                }
    }

    /// The look comes with the action: without one, the column says so.
    @ViewBuilder private var lookSection: some View {
        if action == nil {
            Section("Look") {
                Text("A key gets its look with its action.").foregroundStyle(.secondary)
            }
        } else {
            lookControls
        }
    }

    private var lookControls: some View {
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
                        Picker("Look", selection: Binding { action?.look } set: { action?.look = $0 }) {
                            Text("Same as the deck (\(deckLook.title))").tag(Look?.none)
                            ForEach(Look.allCases, id: \.self) { Text($0.title).tag(Look?.some($0)) }
                        }
                    }
    }

    /// Its extension shows an app's or a file's icon on it, like Apps does.
    private var opensApp: Bool { face?.icon != nil }

    /// What the key shows; keys with an app's icon default to it.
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

    private var extensionAbout: String? {
        action?.extensionRef.flatMap { ref in extensions.first { $0.id == ref.id }?.description }
    }

    private var extensionSettings: [Extension.Setting] {
        guard let ref = action?.extensionRef else { return [] }
        return extensions.first { $0.id == ref.id }?.action(ref.action)?.settings ?? []
    }

    private func setting(_ key: String) -> Binding<String> {
        Binding { action?.settings?[key] ?? "" } set: { action?.settings = (action?.settings ?? [:]).merging([key: $0]) { $1 }.filter { !$0.value.isEmpty } }
    }

    /// For a volume setting: the startup disk as "" (no value), then the other mounted volumes by path.
    /// A chosen volume that isn't connected stays in the list, so the menu still shows it.
    private func volumes(keeping chosen: String?) -> [(path: String, name: String)] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeLocalizedNameKey], options: [.skipHiddenVolumes]) ?? []
        var list: [(path: String, name: String)] = urls.map { url in
            (path: url.path == "/" ? "" : url.path,
             name: (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? url.lastPathComponent)
        }
        if let chosen, !list.contains(where: { $0.path == chosen }) {
            list.append((path: chosen, name: "\(URL(fileURLWithPath: chosen).lastPathComponent) (not connected)"))
        }
        return list
    }

    private func text(_ field: WritableKeyPath<KeyAction, String?>) -> Binding<String> {
        Binding { action?[keyPath: field] ?? "" } set: { action?[keyPath: field] = $0.isEmpty ? nil : $0 }
    }

    /// A switch that stores nothing while it shows its default.
    private func flag(_ field: WritableKeyPath<KeyAction, Bool?>, default value: Bool) -> Binding<Bool> {
        Binding { action?[keyPath: field] ?? value } set: { action?[keyPath: field] = $0 == value ? nil : $0 }
    }

    /// An "app" setting: an app, a file or a folder.
    private func choose(_ key: String) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { setting(key).wrappedValue = url.path }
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
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25))) // an edge on light and dark panels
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

extension Binding {
    /// The same value; every change made through it also does `action`.
    func then(_ action: @escaping () -> Void) -> Binding {
        Binding { wrappedValue } set: { wrappedValue = $0; action() }
    }
}

/// Why Glass is solid on this Mac, when it is.
struct GlassNote: View {
    let look: Look
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        if look == .glass, solid {
            Text("macOS draws Glass solid while Reduce transparency is on, in System Settings → Accessibility → Display.")
                .font(.callout)
                .foregroundStyle(.secondary)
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
        case .goToFolder: "Go to Folder in Finder"
        case .shell: "Run shell command"
        case .ext: "Extension"
        case .level: "Open a level"
        case .back: "Back to the main level"
        case .nextLevel: "Next level"
        case .previousLevel: "Previous level"
        }
    }
}

/// Where a key of your own deck sits, how big it is, and which key presses it. In key units.
private struct KeyPlacement: View {
    @Binding var placed: PlacedKey
    let legend: String?      // as the deck shows it, in your keyboard's language
    let taken: Set<Int>      // keys the deck's other keys are pressed with
    var hidden: Binding<Bool>?
    var wide = false
    let remove: () -> Void

    var body: some View {
        if wide {
            HStack(spacing: 0) {
                panel { placeSection }
                panel { shapeSection }
            }
        } else {
            panel {
                placeSection
                shapeSection
            }
        }
    }

    @ViewBuilder private var placeSection: some View {
                Section("Place and size, in keys") {
                    LabeledContent("Key to press") { TriggerRecorder(key: $placed.key, legend: legend, taken: taken) }
                    number("X", $placed.x)
                    number("Y", $placed.y)
                    number("Width", Binding { placed.w } set: { placed.key.width = $0 == 1 ? nil : max(0.25, $0) }, min: 0.25)
                    number("Height", Binding { placed.h } set: { placed.key.height = $0 == 1 ? nil : max(0.25, $0) }, min: 0.25)
                    if let hidden { Toggle("Hide this key", isOn: hidden) }
                }
                Section {
                    Button("Remove key", role: .destructive, action: remove)
                }
    }

    private var shapeSection: some View {
                Section("Shape") {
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

/// A grouped form for a column of the panel under the deck: as tall as the panel, and it scrolls when there's more.
private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    Form(content: content)
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
}

/// A grouped form as tall as its rows, for a popover.
private func grouped<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    Form(content: content)
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
}
