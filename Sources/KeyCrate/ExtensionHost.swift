import Foundation
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "extensions")

/// Runs extensions only while the deck is open: one process each, JSON lines over stdin/stdout.
/// Closed deck = no extension processes = zero cost.
final class ExtensionHost {
    var onMessage: (ExtensionMessage) -> Void = { _ in }
    private var running: [String: (process: Process, input: FileHandle)] = [:]

    func send(_ ext: Extension, _ event: [String: Any]) {
        guard let input = running[ext.id]?.input ?? start(ext),
              let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        do {
            try input.write(contentsOf: data + Data([0x0A]))
        } catch {
            log.error("write failed id=\(ext.id, privacy: .public)")
        }
    }

    /// EOF on stdin tells each extension the deck is gone; whatever still runs after 2 s is stopped.
    func stopAll() {
        for (id, run) in running {
            try? run.input.close()
            let process = run.process
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard process.isRunning else { return }
                process.terminate()
                log.info("extension terminated id=\(id, privacy: .public)")
            }
        }
        running = [:]
    }

    private func start(_ ext: Extension) -> FileHandle? {
        guard let folder = ext.folder else { return nil }
        let process = Process()
        process.executableURL = folder.appending(path: ext.executable)
        process.currentDirectoryURL = folder
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output // stderr stays inherited, for the extension author
        var buffer = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return handle.readabilityHandler = nil } // extension exited
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                guard let message = try? JSONDecoder().decode(ExtensionMessage.self, from: line) else { continue }
                DispatchQueue.main.async { self?.onMessage(message) }
            }
        }
        do {
            try process.run()
        } catch {
            log.error("extension failed to start id=\(ext.id, privacy: .public) reason=\(error.localizedDescription, privacy: .public)")
            return nil
        }
        log.info("extension started id=\(ext.id, privacy: .public)")
        running[ext.id] = (process, input.fileHandleForWriting)
        return input.fileHandleForWriting
    }
}
