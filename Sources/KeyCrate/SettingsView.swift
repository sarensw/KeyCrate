import AppKit
import SwiftUI

/// The config tool: pick a keyboard, click a key, give it an action. Every change saves immediately.
struct SettingsView: View {
    @Bindable var store: Store
    let preview: (String?) -> Void   // show the real deck at a keyboard's size; nil hides it
    @State private var keyboard = ""   // keyboard shown in the editor
    @State private var selected: String?  // legend of the key being edited, lowercased
    @State private var sizing = false
    @State private var browsing = false
    @State private var system = SystemState()

    var body: some View {
        if let error = store.error {
            // Saving is off until the file parses again, so nothing gets overwritten.
            ContentUnavailableView("config.json has an error", systemImage: "exclamationmark.triangle", description: Text(error))
                .frame(width: 520, height: 320)
        } else {
            editor
        }
    }

    private var ids: [String] { store.layouts.keys.sorted { name($0) < name($1) } }
    private var extensionList: [Extension] { store.extensions.values.sorted { $0.name < $1.name } }
    private func name(_ id: String) -> String { store.layouts[id]?.name ?? id }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Keyboard", selection: $keyboard) {
                ForEach(ids, id: \.self) { Text(name($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if let layout = store.layouts[keyboard] {
                DeckView(layout: layout, actions: store.config.actions(in: layout), unit: 40, system: system,
                         extensions: store.extensions, selected: selected.flatMap { layout.code(for: $0) }) { key in
                    selected = key.isAssignable ? key.label?.lowercased() : nil
                }
                .frame(maxWidth: .infinity)
                if let author = layout.author {
                    Text("Layout by \(author)").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }

            HStack(alignment: .top, spacing: 0) {
                Form {
                    if let label = selected {
                        KeyActionEditor(label: label, action: $store.config.keys[label], extensions: extensionList)
                    } else {
                        Section { Text("Click a key to give it an action.").foregroundStyle(.secondary) }
                    }
                }
                .formStyle(.grouped)
                settingsForm
            }
        }
        .padding(20)
        .frame(minWidth: 860, minHeight: 760)
        .onAppear {
            keyboard = store.config.keyboard(typing: KeyboardType.current, types: store.layouts.compactMapValues(\.type))
            system = .read()
        }
        .onChange(of: store.config) {
            store.save()
            if sizing { preview(keyboard) } // live size while dragging
        }
    }

    private var settingsForm: some View {
        Form {
            Section {
                Picker("Default keyboard", selection: $store.config.keyboard) {
                    ForEach(ids, id: \.self) { Text(name($0)).tag($0) }
                }
                ForEach(ids, id: \.self) { id in
                    Toggle(name(id), isOn: owned(id))
                }
            } header: {
                Text("Your keyboards")
            } footer: {
                Text("The deck shows the keyboard you are typing on, told apart by its ANSI / ISO / JIS shape. When that's not clear, it shows the default.")
            }
            Section("Deck") {
                Slider(value: $store.config.size, in: 32...80, step: 2) {
                    Text("Key size")
                } onEditingChanged: { dragging in
                    sizing = dragging
                    preview(dragging ? keyboard : nil)
                }
                Toggle("Show only assigned keys", isOn: $store.config.hideUnassigned)
                Toggle(isOn: $store.config.silent) {
                    Text("Silent mode")
                    Text("One empty key instead of the keyboard, for keys you know by heart")
                }
                LabeledContent("Config file") {
                    Button("Open config.json") { NSWorkspace.shared.open(Store.configURL) }
                }
            }
            Section("Extensions") {
                ForEach(extensionList, id: \.id) { ext in
                    LabeledContent {
                        Text(ext.version).foregroundStyle(.secondary)
                    } label: {
                        Text(ext.name)
                        Text([ext.author, ext.description].compactMap { $0 }.joined(separator: " · "))
                    }
                }
                LabeledContent("More") {
                    HStack {
                        Button("Open Folder") {
                            try? FileManager.default.createDirectory(at: Store.extensionsDir, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(Store.extensionsDir)
                        }
                        Button("Browse…") { browsing = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $browsing) { BrowseView(store: store) }
    }

    private func owned(_ id: String) -> Binding<Bool> {
        Binding {
            store.config.keyboards.contains(id)
        } set: { on in
            store.config.keyboards.removeAll { $0 == id }
            if on { store.config.keyboards.append(id) }
        }
    }
}

private struct KeyActionEditor: View {
    let label: String
    @Binding var action: KeyAction?
    let extensions: [Extension]

    var body: some View {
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
            default:
                EmptyView()
            }
            if action != nil {
                TextField("Title", text: text(\.title), prompt: Text("Automatic"))
            }
        }
    }

    /// Built-in kinds by raw value; extension actions as "extension:<id>/<action>".
    private var choice: Binding<String?> {
        Binding {
            guard let action else { return nil }
            return action.action == .ext ? "extension:\(action.target ?? "")" : action.action.rawValue
        } set: { tag in
            if let tag, tag.hasPrefix("extension:") {
                action = KeyAction(action: .ext, target: String(tag.dropFirst("extension:".count)))
            } else {
                action = tag.flatMap(KeyAction.Kind.init(rawValue:)).map { KeyAction(action: $0) }
            }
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

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { action?.target = url.path }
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
        }
    }
}

/// Search the registry, install, update and remove extensions.
private struct BrowseView: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var listings: [Listing] = []
    @State private var query = ""
    @State private var status: String?
    @State private var busy: String?

    private var filtered: [Listing] {
        guard !query.isEmpty else { return listings }
        return listings.filter { [$0.name, $0.description ?? "", $0.author ?? ""].contains { $0.localizedCaseInsensitiveContains(query) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search extensions", text: $query).textFieldStyle(.roundedBorder)
                Button("Done") { dismiss() }
            }
            if let status { Text(status).foregroundStyle(.secondary) }
            List(filtered) { listing in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: listing.symbol ?? "puzzlepiece.extension").font(.title2).frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(listing.name).bold()
                            Text(listing.version).foregroundStyle(.secondary)
                        }
                        if let author = listing.author { Text(author).font(.caption).foregroundStyle(.secondary) }
                        if let description = listing.description { Text(description) }
                        if let needs = listing.entitlements, !needs.isEmpty {
                            Text("Needs: \(needs.joined(separator: ", "))").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    actions(listing)
                }
                .padding(.vertical, 4)
            }
        }
        .padding()
        .frame(width: 600, height: 480)
        .task { await load() }
    }

    @ViewBuilder private func actions(_ listing: Listing) -> some View {
        let installed = store.extensions[listing.id]
        let removable = installed?.folder?.path.hasPrefix(Store.extensionsDir.path) ?? false
        if busy == listing.id {
            ProgressView().controlSize(.small)
        } else {
            HStack {
                if removable { Button("Remove") { remove(listing) } }
                if installed?.version != listing.version {
                    Button(installed == nil ? "Install" : "Update") { Task { await install(listing) } }
                } else {
                    Text("Installed").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        guard let registry = store.config.registry.flatMap(URL.init(string:)) else {
            status = "No marketplace yet. Set \"registry\" in config.json to an index.json URL."
            return
        }
        do {
            listings = try await Marketplace.listings(from: registry)
            status = nil
        } catch {
            status = "Couldn't load the registry: \(error.localizedDescription)"
        }
    }

    private func install(_ listing: Listing) async {
        busy = listing.id
        defer { busy = nil }
        do {
            try await Marketplace.install(listing)
            store.load()
        } catch {
            status = "\(error)"
        }
    }

    private func remove(_ listing: Listing) {
        do {
            try Marketplace.remove(listing.id)
            store.load()
        } catch {
            status = error.localizedDescription
        }
    }
}
