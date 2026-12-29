import SwiftUI

/// The chat of a stream, on or past, beside its video.
@MainActor @Observable final class Talk {
    let video: String, player: Player
    private(set) var who: Person?
    private var page: Page?
    init(_ video: String, _ player: Player) {
        self.video = video
        self.player = player
    }
    private(set) var lines: [Line] = []
    private(set) var heard = false  // YouTube has answered
    @ObservationIgnored private var talking: Task<Void, Never>?
    private(set) var pen: String?  // the key to write in the chat, only while the stream is on
    var awaits: Bool { who != nil && !heard && page?.replay == false }
    private(set) var most = 200  // letters in one line of it
    private(set) var shut: String?  // why nothing may be written: YouTube's own words
    var line = ""  // begun and not sent
    private(set) var saying = false
    private(set) var aiming = 0  // an answer has been begun: the field takes the keyboard
    /// An answer in a chat is a line with the other's name before it; YouTube shows it to them marked.
    func answer(_ l: Line) {
        let n = (l.author.hasPrefix("@") ? l.author : "@" + l.author) + " "
        if !line.hasPrefix(n) { line = n + line }
        aiming += 1
    }
    func say() {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let who, let pen, !t.isEmpty, t.count <= most, !saying else { return }
        saying = true
        Store.shared.change("The message was not sent.", by: who, talk: true, back: { [self] in saying = false }) {
            [self] in
            defer { saying = false }
            let l = try await YouTube.shared.say(t, pen, who: who)
            if line.trimmingCharacters(in: .whitespacesAndNewlines) == t { line = "" }
            if let l { hear(Chat(lines: [l])) }
        }
    }
    /// So many lines stand in the window; the file has all of them.
    private static let shown = 2000
    @ObservationIgnored private lazy var record = Record(video)
    @ObservationIgnored private var had: Set<String> = []
    private func hear(_ c: Chat) {
        record.add(c)
        var l = lines + c.lines.filter { had.insert($0.id).inserted }
        if !c.gone.isEmpty || !c.banned.isEmpty {
            for i in l.indices where l[i].gone != true && record.isGone(l[i].id) { l[i].gone = true }
        }
        if l != lines { lines = l.suffix(Self.shown) }
    }
    private func ask(chat t: String, at: Double?) async throws -> Chat {
        do { return try await YouTube.shared.chat(t, at: at, who: who) } catch Fault.signedOut(let w) {
            Store.shared.lost(w)
            who = nil
            return try await YouTube.shared.chat(t, at: at)
        }
    }
    func stop() { talking?.cancel() }
    /// From the beginning, in the name of `p`: another one writes here now, or the page has come.
    func begin(_ page: Page, _ p: Person?) {
        self.page = page
        who = p
        talking?.cancel()
        lines = []
        had = []
        heard = false
        pen = nil
        shut = nil
        guard let first = page.chat else { return }
        let replay = page.replay
        let place = player.place
        talking = Task {
            var first = first
            var token: String? = first
            var whole = false
            /// The whole chat instead of YouTube's choice of it, from the first answer on.
            func all(_ c: Chat) -> Bool {
                guard !whole else { return false }
                whole = true
                if let a = c.all {
                    first = a
                    token = a
                    return true
                }
                return false
            }
            if !replay {
                // What was heard of this stream before, by this window or another, stands there at once.
                let old = record.lines
                had = Set(old.map(\.id))
                lines = old.suffix(Self.shown)
                while let t = token, !Task.isCancelled {
                    guard let c = try? await ask(chat: t, at: nil), !Task.isCancelled else {
                        try? await Task.sleep(for: .seconds(3))
                        continue
                    }
                    heard = true
                    hear(c)
                    if let w = c.write {
                        pen = w
                        most = c.most
                    }
                    if c.write != nil || c.shut != nil { shut = c.shut }
                    if all(c) { continue }
                    token = c.next
                    try? await Task.sleep(for: .seconds(c.wait))
                }
                pen = nil
                return
            }
            // A past stream: what was said is shown as the video comes to it, and read anew after a jump. Between
            // YouTube's lines stand those only ours has.
            var stock: [Line] = []
            var seen = place.seconds
            var until = -1.0
            var begun: Double?
            var from = 0.0
            var ours = record.lines.filter { $0.sent != nil }
            while !Task.isCancelled {
                let now = place.seconds
                if until < 0 || now < seen - 3 || now > max(until, seen) + 30 {
                    stock = []
                    lines = []
                    had = []
                    token = first
                    until = now
                    from = .infinity
                }
                seen = now
                if until < now + 15, let t = token {
                    if let c = try? await ask(chat: t, at: now), !Task.isCancelled {
                        heard = true
                        if all(c) { continue }
                        let new = c.lines.filter { had.insert($0.id).inserted }
                        stock += new
                        until = max(until + 1, stock.last?.at ?? until)
                        token = c.next == t ? nil : c.next
                        if begun == nil {
                            begun = c.lines.lazy.compactMap { l in l.sent.flatMap { s in l.at.map { s - $0 } } }.first
                            if let begun { for i in ours.indices { ours[i].at = ours[i].sent.map { $0 - begun } } }
                        }
                        if let f = new.first?.at { from = min(from, f) }
                        // Ours of the stretch YouTube has now told of whole.
                        let end = token == nil ? .infinity : until
                        let lost =
                            begun == nil
                            ? []
                            : ours.filter { l in
                                l.at.map { $0 >= from && $0 < end } == true && had.insert(l.id).inserted
                            }
                        if !lost.isEmpty { stock = (stock + lost).sorted { ($0.at ?? 0) < ($1.at ?? 0) } }
                    } else {
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                let due = stock.prefix { ($0.at ?? 0) <= now }
                if !due.isEmpty {
                    lines = (lines + due).suffix(Self.shown)
                    stock.removeFirst(due.count)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}
