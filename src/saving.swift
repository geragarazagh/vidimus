import SwiftUI

/// The videos put into Markdown files.
@MainActor @Observable final class Notes {
    static let shared = Notes()
    /// Pressed again while files are being made, it adds to them; all of them come onto the clipboard together.
    func markdown(_ videos: [Video], of from: Screen) {
        guard !videos.isEmpty else { return }
        let all = saveLine + videos.filter { !making($0.id) }
        for v in videos { saveFrom[v.id] = from }
        saveLine = all
        if saving != nil {
            saving?.of = all.count
            return
        }
        saving = (0, all.count)
        Task {
            var files: [Int: URL] = [:]
            var lost: [String] = []
            var thin: [String] = []
            var n = 0
            // Three videos at a time: more, and YouTube begins to take the asker for a robot.
            await withTaskGroup(of: (Int, Result<Markdown.Made, Error>).self) { g in
                var on = 0
                @MainActor func ask() {
                    while on < 3, n < saveLine.count {
                        let i = n
                        let v = saveLine[i]
                        n += 1
                        on += 1
                        g.addTask {
                            do { return (i, .success(try await Markdown.file(v))) } catch {
                                return (i, .failure(error))
                            }
                        }
                    }
                }
                ask()
                while let (i, r) = await g.next() {
                    on -= 1
                    saveDone.insert(i)
                    let v = saveLine[i]
                    switch r {
                    case .success(let m):
                        files[i] = m.file
                        if !m.lacks.isEmpty { thin.append("“\(m.title)”: \(m.lacks.joined(separator: ", "))") }
                        if let s = saveFrom[v.id] { Library.all.forEach { $0.unmark(v.id, in: s) } }
                    case .failure(let e): lost.append("“\(v.title)”: \(e.localizedDescription)")
                    }
                    saving?.done += 1
                    ask()
                }
            }
            let made = files.sorted { $0.key < $1.key }.map(\.value)
            saving = nil
            saveLine = []
            saveDone = []
            saveFrom = [:]
            if !made.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(made as [NSURL])
                ticked = true
                Task {
                    try? await Task.sleep(for: .seconds(Motion.tick))
                    ticked = false
                }
            }
            let say =
                (lost.isEmpty ? [] : ["Not saved:"] + lost)
                + (thin.isEmpty ? [] : ["Saved, but this did not come:"] + thin)
            if !say.isEmpty { Library.front.notice = say.joined(separator: "\n") }
        }
    }
    private(set) var saving: (done: Int, of: Int)?
    private(set) var ticked = false  // the files have just come onto the clipboard
    func making(_ id: String) -> Bool {
        saving != nil && saveLine.indices.contains { saveLine[$0].id == id && !saveDone.contains($0) }
    }
    private var saveDone: Set<Int> = []
    private var saveLine: [Video] = []
    @ObservationIgnored private var saveFrom: [String: Screen] = [:]
}

extension Store {
    func gather(_ name: String, _ want: Want, _ ask: @escaping (String?) async throws -> Rows) {
        guard gathering.insert(name).inserted else {
            Word.shared.say("“\(name)” is being read already.")
            return
        }
        Word.shared.say("Reading “\(name)”…")
        Task {
            defer { gathering.remove(name) }
            do {
                var all: [Video] = []
                var next: String?
                repeat {
                    let r = try await ask(next)
                    all += r.items.compactMap(\.video).filter { v in !v.live && !all.contains { $0.id == v.id } }
                    next = r.next
                } while next != nil && all.count < 5000
                var w = want
                w.folder = name
                Shelf.shared.want(all, w)
            } catch { Library.front.failed(error) }
        }
    }
}
