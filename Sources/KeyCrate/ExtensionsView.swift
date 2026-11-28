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
                    }
                }
            } header: {
                Text("Installed")
            } footer: {
                Text("Every extension runs in its own sandbox, only while a deck shows one of its keys.")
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
