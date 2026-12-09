import AppKit
import SwiftUI

/// The extensions on this Mac: bundled ones and the ones you installed.
struct InstalledPane: View {
    let store: Store

    var body: some View {
        Form {
            Section {
                ForEach(store.extensions.values.sorted { $0.name < $1.name }, id: \.id) { ext in
                    LabeledContent {
                        HStack {
                            Text(ext.version).foregroundStyle(.secondary)
                            if ext.folder?.path.hasPrefix(Store.extensionsDir.path) == true {
                                Button("Remove") { try? Marketplace.remove(ext.id); store.load() }
                            }
                        }
                    } label: {
                        Text(ext.name)
                        Text([ext.author, ext.description].compactMap { $0 }.joined(separator: " · "))
                        if let reach = Extension.reach(ext.network) { Text("Connects to \(reach)") }
                    }
                }
            } header: {
                Text("Installed")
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
}

/// Search the registry, install, update and remove extensions.
struct BrowsePane: View {
    let store: Store
    @State private var listings: [Listing] = []
    @State private var query = ""
    @State private var status: String?
    @State private var busy: String?
    @State private var asking: Listing?   // needs network access it didn't have: ask first

    private var filtered: [Listing] {
        guard !query.isEmpty else { return listings }
        return listings.filter { [$0.name, $0.description ?? "", $0.author ?? ""].contains { $0.localizedCaseInsensitiveContains(query) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search extensions", text: $query).textFieldStyle(.roundedBorder)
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
                        if let reach = Extension.reach(listing.network) {
                            Text("Connects to \(reach)").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    actions(listing)
                }
                .padding(.vertical, 4)
            }
        }
        .padding()
        .task { await load() }
        .alert("Install \(asking?.name ?? "")?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
               presenting: asking) { listing in
            Button("Install") { Task { await install(listing) } }
            Button("Cancel", role: .cancel) {}
        } message: { listing in
            Text("It can connect to \(Extension.reach(listing.network) ?? "nothing"). Everything else stays sealed off.")
        }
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
                    Button(installed == nil ? "Install" : "Update") {
                        // Asks only when it could reach more than before: a new install with network access, or an update that adds some.
                        if Set(listing.network ?? []).isSubset(of: installed?.network ?? []) {
                            Task { await install(listing) }
                        } else {
                            asking = listing
                        }
                    }
                } else {
                    Text("Installed").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        do {
            listings = try await Marketplace.listings(from: Marketplace.registry(store.config))
            status = nil
        } catch {
            status = "Couldn't load the marketplace: \(error.localizedDescription)"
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
