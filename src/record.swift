import Foundation

/// The chat of a stream as it was heard while it was on, a file for each: YouTube's own record of it has no line that
/// was deleted, ours has.
/// One line of the file is one thing that happened, added at the end.
@MainActor final class Record {
    private struct Note: Codable {
        var line: Line?
        var gone: [String]?
    }
    static let folder = Session.folder.appending(path: "Chats")
    private let file: URL
    private(set) var lines: [Line] = []
    private var at: [String: Int] = [:]
    init(_ id: String) {
        file = Self.folder.appending(path: id + ".jsonl")
        guard let d = try? Data(contentsOf: file) else { return }
        let j = JSONDecoder()
        for l in d.split(separator: 10) {
            if let n = try? j.decode(Note.self, from: l) {
                if let x = n.line { put(x) }
                n.gone?.forEach { mark($0) }
            }
        }
    }
    private func put(_ l: Line) {
        if at[l.id] == nil {
            at[l.id] = lines.count
            lines.append(l)
        }
    }
    @discardableResult private func mark(_ id: String) -> Bool {
        guard let i = at[id], lines[i].gone != true else { return false }
        lines[i].gone = true
        return true
    }
    func has(_ id: String) -> Bool { at[id] != nil }
    func isGone(_ id: String) -> Bool { at[id].map { lines[$0].gone == true } ?? false }
    /// What has come, and what was taken back.
    func add(_ c: Chat) {
        let new = c.lines.filter { !has($0.id) }
        new.forEach(put)
        let gone =
            (Array(c.gone)
            + (c.banned.isEmpty ? [] : lines.filter { $0.channelID.map(c.banned.contains) == true }.map(\.id))).filter {
                mark($0)
            }
        guard !new.isEmpty || !gone.isEmpty else { return }
        let j = JSONEncoder()
        let notes = new.map { Note(line: $0) } + (gone.isEmpty ? [] : [Note(gone: gone)])
        var d = Data()
        for n in notes {
            if let x = try? j.encode(n) {
                d += x
                d.append(10)
            }
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: d)
        } else {
            try? d.write(to: file)
        }
    }
}
