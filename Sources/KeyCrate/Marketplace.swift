import CryptoKit
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "marketplace")

/// One entry of a registry's index.json: what Browse shows and what Install downloads.
struct Listing: Decodable, Identifiable {
    var id: String
    var name: String
    var version: String
    var author: String?
    var description: String?
    var symbol: String?
    var network: [String]?        // what it may reach, from its manifest: asked about before installing
    var download: URL
    var sha256: String
}

/// The client side of the marketplace. A registry is static files: index.json plus one zip per extension.
/// KeyCrate's own is built from reviewed source in github.com/sarensw/keycrate-marketplace and served by GitHub Pages.
enum Marketplace {
    static let registry = URL(string: "https://sarensw.github.io/keycrate-marketplace/index.json")!

    static func registry(_ config: Config) -> URL { config.registry.flatMap(URL.init(string:)) ?? registry }

    static func listings(from registry: URL) async throws -> [Listing] {
        struct Index: Decodable { var extensions: [Listing] }
        let (data, _) = try await URLSession.shared.data(from: registry)
        return try JSONDecoder().decode(Index.self, from: data).extensions
    }

    /// Downloads, checks the checksum and the manifest id, then replaces `dir/<id>`.
    // ponytail: HTTPS plus the checksum from index.json. A signature over index.json when a second registry or a mirror needs it.
    static func install(_ listing: Listing, into dir: URL = Store.extensionsDir) async throws {
        let (file, _) = try await URLSession.shared.download(from: listing.download)
        let digest = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        guard digest == listing.sha256 else {
            throw ConfigError(description: "\(listing.name): the download doesn't match its checksum")
        }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        let unzip = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", file.path, staging.path])
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              let folder = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil).first(where: \.hasDirectoryPath) else {
            throw ConfigError(description: "\(listing.name): the package couldn't be unpacked")
        }
        let manifest = try Store.decode(Extension.self, from: folder.appending(path: "manifest.json"))
        guard manifest.id == listing.id else {
            throw ConfigError(description: "\(listing.name): the package contains \(manifest.id)")
        }
        guard Set(manifest.network ?? []) == Set(listing.network ?? []) else { // you agreed to what the listing said
            throw ConfigError(description: "\(listing.name): the package asks for other network access than its listing")
        }
        guard fm.fileExists(atPath: folder.appending(path: "plugin.wasm").path) else {
            throw ConfigError(description: "\(listing.name): the package has no plugin.wasm")
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appending(path: listing.id)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: folder, to: target)
        log.info("installed id=\(listing.id, privacy: .public) version=\(listing.version, privacy: .public)")
    }

    static func remove(_ id: String, from dir: URL = Store.extensionsDir) throws {
        try FileManager.default.removeItem(at: dir.appending(path: id))
        try? FileManager.default.removeItem(at: Store.dataDir.appending(path: id)) // what it kept, e.g. a bridge's key
        log.info("removed id=\(id, privacy: .public)")
    }
}
