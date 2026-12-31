import AppKit
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "favicon")

/// A web page's own icon, for a key that opens it (#82): the biggest one the page names, else /apple-touch-icon.png or /favicon.ico.
enum Favicon {
    static var dir: URL { Store.dir.appending(path: "favicons") }

    /// Downloads the site's icon and keeps it next to the config, named after the site. Nil when it has none that macOS can show.
    static func download(for page: URL) async -> URL? {
        let html = try? await URLSession.shared.data(for: URLRequest(url: page, timeoutInterval: 10))
        let base = html?.1.url ?? page // after redirects, like http → https
        let named = html.map { links(in: String(decoding: $0.0, as: UTF8.self), base: base) } ?? []
        let usual = ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        for url in named + usual {
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 == 200, NSImage(data: data) != nil else { continue }
            let file = dir.appending(path: (page.host() ?? "site") + "." + (url.pathExtension.isEmpty ? "png" : url.pathExtension))
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                log.error("favicon not saved: \(error.localizedDescription, privacy: .public)")
                return nil
            }
            log.info("favicon saved bytes=\(data.count, privacy: .public)")
            return file
        }
        log.info("favicon none found")
        return nil
    }

    /// The icons a page names in its <link> tags, biggest first. An apple-touch-icon without a size counts as 180 px.
    static func links(in html: String, base: URL) -> [URL] {
        let icons = html.matches(of: #/<link\b[^>]*>/#.ignoresCase()).compactMap { tag -> (size: Int, url: URL)? in
            var attributes: [String: String] = [:]
            for match in tag.output.matches(of: #/([A-Za-z-]+)\s*=\s*["']([^"']*)["']/#) { attributes[match.1.lowercased()] = String(match.2) }
            guard let rel = attributes["rel"]?.lowercased(), rel.contains("icon"),
                  let href = attributes["href"], let url = URL(string: href, relativeTo: base)?.absoluteURL else { return nil }
            let size = attributes["sizes"].flatMap { sizes in Int(sizes.prefix(while: \.isNumber)) } ?? (rel.contains("apple-touch-icon") ? 180 : 16)
            return (size, url)
        }
        return icons.sorted { $0.size > $1.size }.map(\.url)
    }
}
