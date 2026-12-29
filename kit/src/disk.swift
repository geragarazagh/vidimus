import AppKit
import OSLog
// What the app keeps between launches: its files and its settings. Everything kept goes through here, so that a file
// that cannot be read is never written over, and one that could not be written is told of.

/// The settings. Called by its link in a terminal the program does not know its own bundle, and `standard` would then
/// be another app's; a check with a folder of its own (AppFolder.test) has settings of its own as well.
nonisolated(unsafe) let settings: UserDefaults = {  // unsafe: it is safe in any thread, Apple only has not said so
    if AppFolder.test == nil, Bundle.main.bundleIdentifier == AppFolder.id { return .standard }
    return UserDefaults(
        suiteName: AppFolder.id + (AppFolder.test.map { ".check." + $0.path.replacing("/", with: ".") } ?? ""))
        ?? .standard
}()

extension NSAlert {
    /// The answer. Opened from the run loop: a modal alert opened from a task holds the main queue, and with it
    /// everything that is under way, until it is closed.
    @MainActor func asked() async -> NSApplication.ModalResponse {
        await withCheckedContinuation { c in
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { c.resume(returning: self.runModal()) }
            }
        }
    }
}

enum Disk {
    private static let log = Logger(subsystem: AppFolder.id, category: "disk")

    /// nil: there is no such file, or it cannot be read. A damaged one is put aside under another name first (one of
    /// each kind, the latest), since the next `write` would be the end of it.
    static func read<T: Decodable>(_ type: T.Type, _ file: URL, _ with: JSONDecoder = JSONDecoder()) -> T? {
        guard let d = data(file) else { return nil }
        do { return try with.decode(type, from: d) } catch {
            log.error("\(file.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            putAside(file)
            return nil
        }
    }
    static func data(_ file: URL) -> Data? {
        do { return try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil } catch {
            log.error("\(file.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            putAside(file)
            return nil
        }
    }
    /// One that is there and cannot be read. It may be allowed to move it even where reading is not.
    private static func putAside(_ file: URL) {
        let aside = file.deletingPathExtension().appendingPathExtension("damaged." + file.pathExtension)
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: file, to: aside)
    }
    /// false: it is not on the disk, and the person has been told, once in a run.
    @discardableResult static func write(_ v: some Encodable, _ file: URL) -> Bool {
        do {
            let d = try JSONEncoder().encode(v)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: file, options: .atomic)
            return true
        } catch {
            failed(file, error)
            return false
        }
    }
    /// At the end of a file that only grows. `surely`: on the disk itself when it returns, whatever happens to the
    /// power.
    @discardableResult static func append(_ d: Data, _ file: URL, surely: Bool = false) -> Bool {
        do {
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: file)
            }
            let h = try FileHandle(forWritingTo: file)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: d)
            if surely { try h.synchronize() }
            return true
        } catch {
            failed(file, error)
            return false
        }
    }
    static func failed(_ file: URL, _ e: Error) {
        log.error("\(file.path, privacy: .public): \(e.localizedDescription, privacy: .public)")
        Task { @MainActor in
            guard !told else { return }
            told = true
            let a = NSAlert()
            a.messageText = "\(AppFolder.name) can’t save what it keeps."
            a.informativeText = e.localizedDescription
            _ = await a.asked()
        }
    }
    @MainActor private static var told = false
}
