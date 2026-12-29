import SwiftUI

extension YouTube.List {
    /// What is put into it stands at its end; in the two lists of every account, at the beginning.
    var last: Bool { if case .other = self { true } else { false } }
    func named(_ on: Bool) -> String {
        switch self {
        case .later: on ? "Add to Watch Later" : "Remove from Watch Later"
        case .liked: on ? "Like" : "Remove Like"
        case .other: on ? "Add to Playlist" : "Remove from Playlist"
        }
    }
}

extension Store {
    /// While something is undone its name stays that of what was done.
    func call(_ name: String) { if !undo.isUndoing, !undo.isRedoing { undo.setActionName(name) } }
    func set(_ l: YouTube.List, _ v: Video, _ on: Bool, _ p: Person, at old: Int? = nil) {
        // A playlist never looked at is changed at YouTube alone, and read when it is opened.
        if case .other = l, feeds[.list(p, l)]?.read ?? .distantPast == .distantPast {
            quiet(l, v, on, p)
            return
        }
        let f = feed(.list(p, l))
        let place = f.items.firstIndex { $0.id == v.id } ?? old
        let stale = f.interrupt()
        func put(_ on: Bool) {
            withAnimation(Motion.move) {
                if on, !f.items.contains(where: { $0.id == v.id }) {
                    f.items.insert(.video(v), at: min(place ?? (l.last ? f.items.count : 0), f.items.count))
                } else if !on {
                    f.items.removeAll { $0.id == v.id }
                }
            }
            if l == .liked {
                for t in tabs where t.own.watching?.video.id == v.id && t.own.watching?.who == p {
                    t.own.watching?.liked = on
                    if on { t.own.watching?.disliked = false }
                }
            }
        }
        // The video being watched is taken out of its list: the next one is then the one that came into its place.
        if !on, let place {
            for t in tabs { if case .watch(let x, .list(p, l)?) = t.screen, x.id == v.id { t.own.spot = place } }
        }
        put(on)
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.set(l, v, !on, p, at: place) } }
        call(l.named(on))
        if stale || l.last { waiting.insert(.list(p, l)) }  // the row's own number at YouTube comes only with the list
        change("“\(v.title)” was not \(on ? "added to" : "taken out of") \(name(l, p)).", by: p, back: { put(!on) }) {
            [self] in
            let row = try await send(l, v.id, on, p)
            keep()
            if l.last { decked += 1 }
            // Its number is a new one now; by the old one YouTube would find nothing.
            f.notes[v.id, default: Note()].set = on ? row : nil
            // Back into a list it goes to its own place, not to where YouTube puts what is added (a playlist's end,
            // Watch Later's beginning).
            guard on, l != .liked, let row, let old, let i = f.items.firstIndex(where: { $0.id == v.id }),
                l == .later ? i > 0 : i + 1 < f.items.count, old > 0 || l.last
            else { return }
            // After the nearest one before it that YouTube has: those between come back after this one, each to its
            // place.
            let before = f.items[..<i].last { f.notes[$0.id]?.set != nil }.flatMap { f.notes[$0.id]?.set }
            try await YouTube.shared.move(row, after: before, in: l.id, who: p)
        }
    }
    @discardableResult private func send(_ l: YouTube.List, _ id: String, _ on: Bool, _ p: Person) async throws
        -> String?
    {
        switch l {
        case .liked:
            try await YouTube.shared.like(id, on ? true : nil, who: p)
            return nil
        case .later: return try await YouTube.shared.later(id, on, who: p)
        case .other(let s): return try await YouTube.shared.put(id, on, in: s, who: p)
        }
    }
    func quiet(_ l: YouTube.List, _ v: Video, _ on: Bool, _ p: Person) {
        func note() {
            undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.set(l, v, !on, p) } }
            call(l.named(on))
        }
        // What it holds is not known here. One that is in it already is not added, and then there is nothing to undo
        // either: Undo would take that one out.
        guard on, case .other(let s) = l, !undo.isUndoing, !undo.isRedoing else {
            note()
            change("“\(v.title)” was not \(on ? "added to" : "taken out of") \(name(l, p)).", by: p) {
                try await self.send(l, v.id, on, p)
                self.decked += 1
            }
            return
        }
        change("“\(v.title)” was not added to \(name(l, p)).", by: p) {
            guard try await !YouTube.shared.holders(v.id, who: p).contains(s) else { return }
            try await self.send(l, v.id, on, p)
            note()
            self.decked += 1
        }
    }
    /// As it is called where something is told of it.
    private func name(_ l: YouTube.List, _ p: Person) -> String {
        switch l {
        case .later: "Watch Later"
        case .liked: "Liked"
        case .other(let id): has[p]?.decks.first { $0.id == id }.map { "“\($0.name)”" } ?? "the playlist"
        }
    }
    /// A change already seen on the screen; if YouTube does not take it, `back` undoes it there and it is told as
    /// `what`. `talk`: a comment or a word in a chat, which waits for no list.
    func change(
        _ what: String, by p: Person, talk: Bool = false, back: @escaping @MainActor () -> Void = {},
        _ f: @escaping @MainActor () async throws -> Void
    ) { changes.make(what, line: p.id + (talk ? " talk" : ""), back: back, f) }
    /// A dislike takes the like away, as at YouTube.
    func dislike(_ v: Video, _ on: Bool, _ p: Person) {
        let liked =
            holds(.liked, v.id, p)
            || tabs.contains {
                $0.own.watching?.video.id == v.id && $0.own.watching?.who == p && $0.own.watching?.liked == true
            }
        func put(_ on: Bool, _ like: Bool) {
            for t in tabs where t.own.watching?.video.id == v.id && t.own.watching?.who == p {
                t.own.watching?.disliked = on
                t.own.watching?.liked = like
            }
        }
        put(on, false)
        if liked { withAnimation(Motion.move) { feed(.list(p, .liked)).items.removeAll { $0.id == v.id } } }
        undo.registerUndo(withTarget: self) { t in
            MainActor.assumeIsolated { if liked { t.set(.liked, v, true, p) } else { t.dislike(v, !on, p) } }
        }
        call(on ? "Dislike" : "Remove Dislike")
        change(
            "“\(v.title)” was not \(on ? "disliked" : "changed").", by: p,
            back: {
                put(!on, liked)
                if liked { self.load(.list(p, .liked)) }
            }
        ) { try await YouTube.shared.like(v.id, on ? false : nil, who: p) }
    }

    // MARK: channels followed, playlists, what is not wanted

    /// Watched here a moment ago: the covers say so before the lists are read anew.
    func saw(_ id: String, _ part: Double, _ at: Double, _ p: Person) {
        late["\(p.id) \(id)"] = (part, at, .now)
        of(p) { v in
            if v.id == id {
                v.seen = part
                v.from = at > 0 ? at : nil
            }
        }
    }
    /// The videos in the lists of one account.
    func of(_ p: Person, _ f: (inout Video) -> Void) {
        for (s, l) in feeds {
            switch s {
            case .list(p, _), .part(p, _), .search, .channel, .playlist:
                for (i, x) in l.items.enumerated() {
                    if case .video(var v) = x {
                        f(&v)
                        if .video(v) != x { l.items[i] = .video(v) }
                    }
                }
            default: break
            }
        }
    }
    /// A list read in the first minutes after may not know it yet.
    func known(_ s: Screen, _ l: [Item]) -> [Item] {
        guard !late.isEmpty else { return l }
        switch s {
        case .list(let p, _), .part(let p, _):
            return l.map { x in
                guard case .video(var v) = x, let w = late["\(p.id) \(v.id)"], w.when > .now - 120 else { return x }
                v.seen = w.part
                v.from = w.at > 0 ? w.at : nil
                return .video(v)
            }
        default: return l
        }
    }
    func forget(_ p: Person, _ id: String? = nil) {
        for k in late.keys where id.map({ k == "\(p.id) \($0)" }) ?? k.hasPrefix(p.id + " ") { late[k] = nil }
        if let id { Places.shared[id] = 0 } else { Places.shared.clear() }
        of(p) { v in
            if id == nil || v.id == id {
                v.seen = nil
                v.from = nil
            }
        }
    }
    /// Its page is opened: the dot of something new goes.
    func seen(_ id: String) {
        for p in has.keys {
            note(p) { h in if let i = h.follows.firstIndex(where: { $0.id == id }) { h.follows[i].fresh = false } }
        }
    }
    func follows(_ id: String, _ p: Person?) -> Bool {
        p.flatMap { has[$0]?.follows.contains { $0.id == id } } ?? false
    }
    func follow(_ id: String, _ name: String, _ art: String?, _ on: Bool, key: String?, _ p: Person) {
        func put(_ on: Bool) {
            note(p) { h in
                if on {
                    if !h.follows.contains(where: { $0.id == id }) {
                        h.follows.append(.init(id: id, name: name, art: art))
                        h.follows.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    }
                } else {
                    h.follows.removeAll { $0.id == id }
                }
            }
            feeds[.channel(id)]?.follow?.on = on
            for t in tabs where t.own.watching?.who == p { t.own.watching?.follows(id, on) }
        }
        put(on)
        undo.registerUndo(withTarget: self) { t in
            MainActor.assumeIsolated { t.follow(id, name, art, !on, key: nil, p) }
        }
        call(on ? "Subscribe" : "Unsubscribe")
        change("\(name) was not \(on ? "subscribed" : "unsubscribed") to.", by: p, back: { put(!on) }) {
            try await YouTube.shared.follow(id, on, key: key, who: p)
        }
    }
    func ring(_ b: Follow.Bell, of id: String, _ p: Person) {
        let shown =
            feeds[.channel(id)]?.follow
            ?? tabs.lazy.filter { $0.own.watching?.who == p }.compactMap { $0.own.watching?.page }
            .first { $0.channel?.id == id }?.follow
        let old = shown?.bells.first(where: \.on)?.name
        func set(_ name: String) {
            func put(_ f: Follow?) -> Follow? {
                var f = f
                if let n = f?.bells {
                    f?.bells = n.map {
                        var x = $0
                        x.on = x.name == name
                        return x
                    }
                }
                return f
            }
            feeds[.channel(id)]?.follow = put(feeds[.channel(id)]?.follow)
            for t in tabs where t.own.watching?.who == p { t.own.watching?.rang(id, put) }
        }
        set(b.name)
        change("The bell of the channel was not changed.", by: p, back: { if let old { set(old) } }) {
            try await YouTube.shared.ring(b.key, who: p)
        }
    }
    func create(_ name: String, _ videos: [Video], _ p: Person) {
        change("The playlist “\(name)” was not made.", by: p) { [self] in
            let id = try await YouTube.shared.create(name, videos.map(\.id), who: p)
            note(p) {
                $0.decks.insert(
                    Deck(
                        id: id, name: name, art: nil, count: "\(videos.count) video\(videos.count == 1 ? "" : "s")",
                        first: videos.first?.id, mine: true), at: 0)
            }
            decked += 1
            if feeds[.part(p, .playlists)] != nil { waiting.insert(.part(p, .playlists)) }
        }
    }
    func rename(_ d: Deck, _ name: String, _ p: Person) {
        guard name != d.name else { return }
        func put(_ n: String) {
            note(p) { h in if let i = h.decks.firstIndex(where: { $0.id == d.id }) { h.decks[i].name = n } }
            feeds[.list(p, .other(d.id))]?.title = n
            if let f = feeds[.part(p, .playlists)] {
                f.items = f.items.map {
                    if case .deck(var x) = $0, x.id == d.id {
                        x.name = n
                        return .deck(x)
                    } else {
                        return $0
                    }
                }
            }
        }
        put(name)
        var new = d
        new.name = name
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.rename(new, d.name, p) } }
        call("Rename Playlist")
        change("“\(d.name)” was not renamed.", by: p, back: { put(d.name) }) {
            try await YouTube.shared.rename(d.id, name, who: p)
        }
    }
    /// Asked first: YouTube gives a deleted playlist back to nobody.
    func delete(_ d: Deck, _ p: Person) {
        let was = has[p]?.decks.enumerated().first { $1.id == d.id }
        note(p) { $0.decks.removeAll { $0.id == d.id } }
        let f = feeds[.part(p, .playlists)]
        let row = f?.items.enumerated().first { $1.id == d.id }
        withAnimation(Motion.move) { f?.items.removeAll { $0.id == d.id } }
        Library.all.forEach { l in
            let mine = Screen.list(p, .other(d.id))
            let was = l.screen
            l.nav.change(
                { s in
                    if s == mine { return nil }
                    if case .watch(let v, mine) = s { return .watch(v, from: nil) }
                    return s
                }, or: .list(p, .later))
            // An open video stays as it is; only a page that is gone gives way to another.
            if was == mine { l.shown(l.screen) }
        }
        feeds[.list(p, .other(d.id))] = nil
        change(
            "“\(d.name)” was not deleted.", by: p,
            back: {
                if let (i, d) = was { self.note(p) { $0.decks.insert(d, at: min(i, $0.decks.count)) } }
                if let f, let (i, x) = row { f.items.insert(x, at: min(i, f.items.count)) }
            }
        ) { try await YouTube.shared.delete(d.id, who: p) }
    }
    /// The videos to the place before `next` (nil: the end), at once here and one after another at YouTube.
    func move(_ ids: [String], before next: String?, in l: YouTube.List, _ p: Person) {
        let f = feed(.list(p, l))
        let old = f.items
        let moved = old.filter { ids.contains($0.id) }
        guard !moved.isEmpty, next.map({ !ids.contains($0) }) ?? true else { return }
        var new = old.filter { !ids.contains($0.id) }
        new.insert(contentsOf: moved, at: next.flatMap { n in new.firstIndex { $0.id == n } } ?? new.count)
        guard new != old, moved.allSatisfy({ f.notes[$0.id]?.set != nil }) else { return }
        let stale = f.interrupt()
        withAnimation(Motion.move) { f.items = new }
        if stale { waiting.insert(.list(p, l)) }
        let after = old.firstIndex { $0.id == moved.last?.id }.flatMap { i in
            old[(i + 1)...].first { !ids.contains($0.id) }?.id
        }
        undo.registerUndo(withTarget: self) { t in MainActor.assumeIsolated { t.move(ids, before: after, in: l, p) } }
        call(moved.count == 1 ? "Move Video" : "Move Videos")
        change(
            "The order was not changed.", by: p,
            back: {
                // As it was, but for what has gone from it or come into it since.
                let now = Set(f.items.map(\.id))
                let was = Set(old.map(\.id))
                withAnimation(Motion.move) {
                    f.items = old.filter { now.contains($0.id) } + f.items.filter { !was.contains($0.id) }
                }
            }
        ) {
            for m in moved {
                // The one before it may have come a moment ago and have no number yet: without it YouTube would put
                // the video at the very top.
                guard let i = new.firstIndex(of: m), let row = f.notes[m.id]?.set,
                    i == 0 || f.notes[new[i - 1].id]?.set != nil
                else { throw Fault.odd() }
                try await YouTube.shared.move(
                    row, after: i == 0 ? nil : f.notes[new[i - 1].id]?.set, in: l.id, who: p)
            }
        }
    }
    /// A video that is not to be shown, or its whole channel; one row out of the history.
    enum Away { case video, channel, past }
    func send(away v: Video, _ how: Away, in s: Screen, _ p: Person) {
        guard let f = feeds[s], let n = f.notes[v.id],
            let key =
                switch how {
                case .video: n.hide
                case .channel: n.mute
                case .past: n.forget
                }
        else { return }
        let old = f.items
        withAnimation(Motion.move) {
            f.items.removeAll {
                $0.id == v.id || (how == .channel && v.channelID != nil && $0.video?.channelID == v.channelID)
            }
        }
        if how == .past {
            f.items = f.items.enumerated().filter { i, x in
                if case .day = x { return i + 1 < f.items.count && f.items[i + 1].video != nil }
                return true
            }.map(\.element)
        }  // a day with nothing left in it
        let left = Set(f.items.map(\.id))
        let gone = old.enumerated().filter { !left.contains($0.element.id) }.map { ($0.offset, $0.element) }
        if how == .past { forget(p, v.id) }
        change(
            "“\(v.title)” was not taken away.", by: p,
            back: {
                // Each to its place, and only what this one took away.
                let now = Set(f.items.map(\.id))
                withAnimation(Motion.move) {
                    for (i, x) in gone where !now.contains(x.id) { f.items.insert(x, at: min(i, f.items.count)) }
                }
            }
        ) { try await YouTube.shared.tell(key, who: p) }
    }
    func read(_ n: News, _ p: Person) {
        guard n.fresh, let s = n.read else { return }
        let f = feed(.part(p, .notifications))
        if let i = f.items.firstIndex(where: { $0.id == n.id }) {
            var n = n
            n.fresh = false
            f.items[i] = .news(n)
        }
        // Not told to anybody if it does not get through: it stands there as new again the next time.
        Task { try? await YouTube.shared.take(s, who: p) }
    }
    /// A line of a notification's own menu. One hidden goes at once, and comes back if YouTube does not take it.
    func take(_ s: News.Step, of n: News, _ p: Person) {
        let f = feed(.part(p, .notifications))
        let old = f.items
        withAnimation(Motion.move) {
            if s.hides {
                f.items.removeAll { $0.id == n.id }
                // a heading with nothing left under it
                f.items = f.items.enumerated().filter { i, x in
                    if case .day = x, i + 1 == f.items.count { return false }
                    if case .day = x, case .day = f.items[i + 1] { return false }
                    return true
                }.map(\.element)
            } else {
                // Asked for once, the line is no more in the menus: the channel's other notifications have it too.
                f.items = f.items.map {
                    guard case .news(var x) = $0 else { return $0 }
                    x.steps.removeAll { $0.stops && $0.name == s.name }
                    return .news(x)
                }
            }
        }
        if f.items.isEmpty, f.next == nil { note(p) { $0.bell = nil } }
        change(
            "The notification was not changed.", by: p,
            back: {
                f.items = old
                self.note(p) { $0.bell = $0.bell ?? 0 }
            }
        ) { try await YouTube.shared.take(s, who: p) }
    }
    func pastTurn(_ p: Person) {
        change("The watch history was not switched.", by: p) { [self] in
            guard let k = try await YouTube.shared.past(p).turn else { throw Fault.odd() }
            try await YouTube.shared.tell(k, who: p)
            surveyed[p] = nil
            Task {
                try? await Task.sleep(for: .seconds(1))
                survey(p)
            }
        }
    }
    func pastClear(_ p: Person) {
        change("The watch history was not cleared.", by: p) { [self] in
            guard let k = try await YouTube.shared.past(p).clear else {
                throw Fault.refused("YouTube offered nothing to clear.")
            }
            try await YouTube.shared.tell(k, who: p)
            forget(p)
            if let f = feeds[.part(p, .history)] {
                withAnimation(Motion.move) {
                    f.items = []
                    f.next = nil
                }
            }
        }
    }
}
