import AppKit
import SwiftUI

/// The extensions on this Mac: bundled ones and the ones you installed.
struct InstalledPane: View {
    let store: Store

    var body: some View {
        Form {
            Section {
                ForEach(store.extensions.values.sorted { $0.name < $1.name }, id: \.id) { row($0) }
            } header: {
                VStack(alignment: .leading, spacing: 22) {
                    PageHeader(title: "Installed", subtitle: "Everything a key can do comes from an extension, KeyCrate's own too.") {
                        Tile(symbol: "puzzlepiece.extension.fill", color: .green, size: 48)
                    }
                    Text("^[\(store.extensions.count) extension](inflect: true)")
                }
            } footer: {
                Text("Extensions are WebAssembly, KeyCrate's own too. They run sealed off inside KeyCrate while the deck is open, and for a moment when it changes, so their keys are ready. They open things or change the volume only when you press one of their keys, and connect only to what you agreed to when you installed them.")
            }
            Section {
                LabeledContent("Your extensions") {
                    Button("Open Folder") {
                        try? FileManager.default.createDirectory(at: Store.extensionsDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Store.extensionsDir)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ ext: Extension) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Tile(symbol: ext.actions.first?.symbol ?? "puzzlepiece.extension.fill",
                 color: ext.actions.first?.color.flatMap(Color.init(hex:)) ?? DeckPage.color(.ext), size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ext.name).fontWeight(.medium)
                    if ext.bundled { Badge("Built in") } else if let author = ext.author { Text(author).foregroundStyle(.secondary) }
                }
                if let description = ext.description {
                    Text(description).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Permissions(network: ext.network)
            }
            Spacer(minLength: 12)
            Text(ext.version).monospacedDigit().foregroundStyle(.secondary)
            if ext.folder?.path.hasPrefix(Store.extensionsDir.path) == true {
                Button("Remove") { try? Marketplace.remove(ext.id); store.load() }
            }
        }
        .padding(.vertical, 3)
    }
}

/// What an extension may reach outside its sandbox: "Permissions:", then one per line. Nothing when it needs none.
struct Permissions: View {
    let network: [String]?

    var body: some View {
        let names = Extension.permissions(network)
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Permissions:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(names, id: \.self) { name in
                    Label {
                        Text(name).foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: name == Extension.localNetwork ? "wifi" : "globe").foregroundStyle(.orange)
                    }
                    .font(.caption)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// Search the registry, install, update and remove extensions.
struct BrowsePane: View {
    let store: Store
    @State private var listings: [Listing] = []
    @State private var query = ""
    @State private var status: String?
    @State private var busy: String?
    @State private var asking: Listing?   // needs network access it didn't have: ask first
    @State private var loading = true

    private var filtered: [Listing] {
        guard !query.isEmpty else { return listings }
        return listings.filter { [$0.name, $0.description ?? "", $0.author ?? ""].contains { $0.localizedCaseInsensitiveContains(query) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Browse", subtitle: "More for your keys, from the KeyCrate marketplace. Each one is built from source that was reviewed.") {
                    Tile(symbol: "bag.fill", color: .orange, size: 48)
                }
                SearchField(prompt: "Search extensions", text: $query)
                if listings.isEmpty, let status {
                    ContentUnavailableView("Couldn't load the marketplace", systemImage: "wifi.exclamationmark", description: Text(status))
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    if let status { Label(status, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    if filtered.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                        ForEach(filtered) { card($0) }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 732) // Installed's grouped form is 704 wide: switching between the two keeps the header in place
            .frame(maxWidth: .infinity)
        }
        .task { await load() }
        .alert("Install \(asking?.name ?? "")?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
               presenting: asking) { listing in
            Button("Install") { Task { await install(listing) } }
            Button("Cancel", role: .cancel) {}
        } message: { listing in
            let names = Extension.permissions(listing.network)
            Text(names.isEmpty ? "It needs no permissions: it runs sealed off."
                 : (["Permissions:"] + names.map { "• " + $0 } + ["", "Everything else stays sealed off."]).joined(separator: "\n"))
        }
    }

    private func card(_ listing: Listing) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Tile(symbol: listing.symbol ?? "puzzlepiece.extension.fill", color: Self.color(listing.id), size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(listing.name).font(.headline)
                    Text([listing.author, listing.version].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                actions(listing)
            }
            if let description = listing.description {
                Text(description).font(.callout).foregroundStyle(.secondary).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            Permissions(network: listing.network)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }

    /// The same color for an extension every time: one of a few, picked by its id.
    private static func color(_ id: String) -> Color {
        let colors: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green]
        return colors[id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % colors.count]
    }

    @ViewBuilder private func actions(_ listing: Listing) -> some View {
        let installed = store.extensions[listing.id]
        let removable = installed?.folder?.path.hasPrefix(Store.extensionsDir.path) ?? false
        if busy == listing.id {
            ProgressView().controlSize(.small)
        } else {
            HStack {
                if removable { Button("Remove") { remove(listing) }.buttonBorderShape(.capsule) }
                if installed?.version != listing.version {
                    Button(installed == nil ? "Install" : "Update") {
                        // Asks only when it could reach more than before: a new install with network access, or an update that adds some.
                        if Set(listing.network ?? []).isSubset(of: installed?.network ?? []) {
                            Task { await install(listing) }
                        } else {
                            asking = listing
                        }
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                } else {
                    Label("Installed", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
                }
            }
        }
    }

    private func load() async {
        do {
            listings = try await Marketplace.listings(from: Marketplace.registry(store.config))
            status = nil
            loading = false
        } catch {
            status = error.localizedDescription
            loading = false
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
