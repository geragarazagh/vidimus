import SwiftUI

extension Library {
    /// A press on a link in a text.
    func follow(_ u: URL, aside: Bool) {
        if u.scheme == "vidimus-time" {
            if let t = Double(u.absoluteString.dropFirst("vidimus-time:".count)) {
                player.seek(t)
                player.play()
            }
        } else if u.scheme == "vidimus-channel" {
            let s = Screen.channel(String(u.absoluteString.dropFirst("vidimus-channel:".count)))
            if aside { self.aside(s) } else { nav.go(s) }
        } else if !arrive(u, behind: aside), ["http", "https", "mailto"].contains(u.scheme?.lowercased()) {
            NSWorkspace.shared.open(u)
        }
    }
    /// It leads to a place in this app.
    func leads(_ u: URL) -> Bool {
        u.scheme != "vidimus-time"
            && ["youtube.com", "youtu.be", "www.youtube.com", "m.youtube.com"].contains(u.host())
    }
    /// As it is to be copied: a time is an address too, of the video at that second.
    func address(_ u: URL) -> String {
        u.scheme == "vidimus-time"
            ? "https://youtu.be/\(watching?.video.id ?? "")?t=\(Int(Double(u.absoluteString.dropFirst("vidimus-time:".count)) ?? 0))"
            : u.absoluteString
    }
    func address(_ s: Screen) -> String? {
        switch s {
        case .watch(let v, _): "https://youtu.be/\(v.id)"
        case .channel(let c): "https://www.youtube.com/channel/\(c)"
        case .playlist(let p): "https://www.youtube.com/playlist?list=\(p)"
        case .search(let q):
            URL(string: "https://www.youtube.com/results")?.appending(queryItems: [
                URLQueryItem(name: "search_query", value: q)
            ]).absoluteString
        case .list(_, .other(let i)): "https://www.youtube.com/playlist?list=\(i)"
        case .blank, .list, .part, .downloads: nil
        }
    }

    /// What is typed or pasted into the search field: a link is opened, words are searched for.
    func search() {
        // A link is a link wherever the field looks.
        if here, place != nil, link(query) { return }
        guard here, place != nil else {
            search(query)
            return
        }
        if case .channel = screen, let f = shown {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            f.find = q.isEmpty ? nil : q
            anew(f)
        }
    }
    func search(_ words: String) {
        let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        here = false
        if !link(q) { go(.search(q)) }
    }
    func link(_ s: String) -> Bool {
        let q = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.contains("."), !q.contains(" "), let u = URL(string: q.hasPrefix("http") ? q : "https://" + q), open(u)
        else { return false }
        query = ""
        return true
    }
    /// The video an address leads to, for what opens it in a tab behind.
    static func film(_ u: URL) -> Screen? {
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard u.path == "/watch", let id = q.first(where: { $0.name == "v" })?.value else { return nil }
        return .watch(Video(id: id, title: "", said: q.first { $0.name == "lc" }?.value), from: nil)
    }
    /// A link to YouTube, from Telegram or anywhere else.
    @discardableResult func open(_ u: URL) -> Bool {
        guard let host = u.host()?.replacing(#/^(www|m)\./#, with: "") else { return false }
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let part = Array(u.pathComponents.dropFirst())
        func value(_ n: String) -> String? { q.first { $0.name == n }?.value }
        func video(_ id: String?) -> Bool {
            guard let id, id.wholeMatch(of: #/[A-Za-z0-9_-]{11}/#) != nil else { return false }
            // A link into a playlist brings the playlist along; a mix, which YouTube makes up itself, does not.
            let l = value("list").flatMap { l in
                mine(l) ?? (["PL", "UU", "FL", "OLAK"].contains { l.hasPrefix($0) } ? Screen.playlist(l) : nil)
            }
            var v = Shelf.shared.saved.first { $0.id == id }?.video ?? Video(id: id, title: "")
            v.said = value("lc")
            land(
                .watch(v, from: l),
                at: (value("t") ?? value("start")).flatMap(Self.moment))
            return true
        }
        if host == "youtu.be" { return video(part.first) }
        guard host == "youtube.com" else { return false }
        switch part.first ?? "" {
        case "watch": return video(value("v"))
        case "live", "shorts", "embed", "v": return video(part.dropFirst().first)
        case "playlist":
            guard let l = value("list") else { return false }
            land(mine(l) ?? .playlist(l))
            return true
        case "results":
            guard let w = value("search_query") else { return false }
            land(.search(w))
            return true
        case "channel":
            guard part.count > 1 else { return false }
            visit(channel: part[1], part.last)
            return true
        case let c where c.hasPrefix("@") || ["c", "user"].contains(c):
            let base = "https://www.youtube.com/" + (c.hasPrefix("@") ? c : part.prefix(2).joined(separator: "/"))
            let (a, h, here) = (apart, behind, leaf)
            // The answer takes a moment: if another tab was gone to by then, it does not take that one's place.
            Task {
                do {
                    let c = try await YouTube.shared.channel(at: base)
                    let gone = !a && leaf !== here
                    (apart, behind) = (a || gone, h || gone)
                    visit(channel: c, part.last)
                    (apart, behind) = (false, false)
                } catch { notice = error.localizedDescription }
            }
            return true
        default: return false
        }
    }
    /// Where a playlist opens: an account's own through the account, or a private one would be refused.
    func place(of d: Deck) -> Screen {
        if case .part(let p, _) = screen { return .list(p, .other(d.id)) }
        return mine(d.id) ?? .playlist(d.id)
    }
    /// A list of an account signed in to, opened through it: a guest is not shown a private one.
    func mine(_ id: String) -> Screen? {
        if let a = acting, id == "WL" || id == "LL" { return .list(a, id == "WL" ? .later : .liked) }
        return Person.all.first { signed.contains($0) && store.has[$0]?.decks.contains { $0.id == id } == true }.map {
            .list($0, .other(id))
        }
    }
    func visit(channel id: String, _ last: String?) {

        let f = feed(.channel(id))
        let t: Tab? = last == "community" ? .posts : last.flatMap(Tab.init)
        if let t, f.tab != t {
            f.tab = t
            f.items = []
            f.next = nil
            f.sorts = [:]
            f.sort = "Latest"
            f.read = .distantPast
        }
        land(.channel(id))
    }
    /// «90», «90s», «1h2m3s» to seconds.
    static func moment(_ s: String) -> Double? {
        if let n = Double(s) { return n }
        guard let m = s.wholeMatch(of: #/(?:([0-9]+)h)?(?:([0-9]+)m)?(?:([0-9]+)s)?/#) else { return nil }
        return [(m.1, 3600.0), (m.2, 60), (m.3, 1)].reduce(0) { $0 + (Double($1.0 ?? "") ?? 0) * $1.1 }
    }
}
