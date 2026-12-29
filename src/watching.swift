import SwiftUI

/// What stands around the open video.
@MainActor @Observable final class Watching {
    private(set) var video: Video
    private(set) var who: Person?
    private(set) var page: Page?
    private(set) var text = ""
    private(set) var comments: [Comment] = []
    private(set) var count = ""
    private(set) var sorts: [(name: String, token: String)] = []
    private(set) var sort = "Top"
    private(set) var loading = true
    private(set) var fault: String?
    private(set) var answers: [String: [Comment]] = [:]
    private(set) var asking: Set<String> = []
    /// Of these comments only the answer a link led to is shown.
    private(set) var teased: Set<String> = []
    var liked: Bool?
    var disliked: Bool?
    private(set) var offered: [Video] = []  // what YouTube recommends beside it, with the titles as everywhere here
    /// The channel was subscribed to or left, or its bell set, from anywhere in the app.
    func follows(_ id: String, _ on: Bool) { if page?.channel?.id == id { page?.follow?.on = on } }
    func rang(_ id: String, _ f: (Follow?) -> Follow?) { if page?.channel?.id == id { page?.follow = f(page?.follow) } }
    var chatting = false  // on the whole screen, where the chat and the comments share one place
    /// A stream has its chat beside the video. Known from the first answer about the video, before its picture, so
    /// nothing moves later.
    var hasChat: Bool { page.map { $0.chat != nil } ?? player.reel.map { $0.live || $0.wasLive } ?? video.live }
    var answering: Comment? { didSet { if answering != nil { lost = false } } }
    /// The comments put into another language: the words, kept, and those that stand so now.
    var said: [String: String] = [:]
    var turned: Set<String> = []
    func words(_ c: Comment) -> String { turned.contains(c.id) ? said[c.id] ?? c.text : c.text }
    private(set) var editing: Comment?  // one's own, being written anew in the same field
    /// The account was changed while an answer was written: its words stay, but are not sent until Reply is pressed
    /// again, or they would stand as a comment of their own.
    @ObservationIgnored private var lost = false
    func edit(_ c: Comment?) {
        if c != nil, editing == nil { before = (draft, answering) }
        withAnimation(Motion.move) {
            answering = c == nil ? before.to : nil
            editing = c
        }
        draft = c?.text ?? before.text
        if c == nil { before = ("", nil) }
    }
    // what was begun when the editing began, and to whom
    @ObservationIgnored private var before: (text: String, to: Comment?) = ("", nil)
    @ObservationIgnored private var stored: String?  // the draft this one began with
    /// Gone at once; if YouTube does not take it, it stands in its place again.
    func drop(_ c: Comment) {
        guard let who, let key = c.drop else { return }
        let at = comments.firstIndex { $0.id == c.id }
        let under = answers.first { $1.contains { $0.id == c.id } }?.key
        let place = under.flatMap { answers[$0]?.firstIndex { $0.id == c.id } }
        withAnimation(Motion.move) {
            comments.removeAll { $0.id == c.id }
            for k in answers.keys { answers[k]?.removeAll { $0.id == c.id } }
        }
        Store.shared.change(
            "The comment was not deleted.", by: who, talk: true,
            back: { [weak self] in
                guard let self else { return }
                if let at { comments.insert(c, at: min(at, comments.count)) }
                if let under, let place, let n = answers[under]?.count { answers[under]?.insert(c, at: min(place, n)) }
            }
        ) { try await YouTube.shared.vote(key, who: who) }
    }
    private func rewrite(_ c: Comment, _ t: String, _ who: Person) {
        guard let key = c.change else { return }
        sending = true
        Store.shared.change("The comment was not changed.", by: who, talk: true, back: { [self] in sending = false }) {
            [self] in
            defer { sending = false }
            try await YouTube.shared.rewrite(t, key, deep: c.deep, who: who)
            said[c.id] = nil
            turned.remove(c.id)
            withAnimation(Motion.move) {
                if editing?.id == c.id {  // not if the account was changed meanwhile, or another one is being edited
                    draft = before.text
                    answering = before.to
                    before = ("", nil)
                    editing = nil
                }
                if let i = comments.firstIndex(where: { $0.id == c.id }) { comments[i].text = t }
                for k in answers.keys {
                    if let i = answers[k]?.firstIndex(where: { $0.id == c.id }) { answers[k]?[i].text = t }
                }
            }
        }
    }
    var draft = "" { didSet { if draft.isEmpty { lost = false } } }
    private(set) var sending = false
    @ObservationIgnored private var next: String?
    @ObservationIgnored private var write: String?
    @ObservationIgnored private var works: [Task<Void, Never>] = []
    var canWrite: Bool { who != nil && (write != nil || answering != nil) }
    private(set) var ready = false  // the first page of comments is here

    /// The comment the link leads to; `due`: the page is still to go down to it, once for a link.
    private(set) var aimed: String?
    var due = false
    @ObservationIgnored private var led = false
    func lead(to c: String) {
        aimed = c
        led = false
        works.append(Task { await read() })
    }

    let player: Player
    let talk: Talk
    init(_ v: Video, who: Person?, _ player: Player) {
        aimed = v.said
        talk = Talk(v.id, player)
        video = v
        self.who = who
        self.player = player
        if let d = Store.shared.drafts[v.id], d.who == who {
            draft = d.text
            stored = d.text
            answering = d.to
        }
        again()
        tell()
    }
    /// What is recommended is asked for its titles only when it is to be seen.
    func recommend() {
        guard offered.isEmpty, Store.shared.recommends(who), let m = page?.more, !m.isEmpty else { return }
        works.append(
            Task {
                let n = await YouTube.shared.named(m)
                if !Task.isCancelled { offered = n }
            })
    }
    /// An account whose watch history is on tells YouTube what is watched, as the site does: that it has begun, and
    /// every forty seconds the stretch seen since. YouTube's own page (`bySite`) tells it by itself.
    @ObservationIgnored private var telling: Task<Void, Never>?
    private func tell() {
        telling?.cancel()
        telling = Task { [player] in
            guard !video.live, let who, Store.shared.has[who]?.records == true,
                var r = try? await YouTube.shared.report(video.id, who: who), !Task.isCancelled
            else { return }
            let asked = Date.now
            if let s = r.from, player.video?.id == video.id { player.aim(s) }
            while !(player.playing && !player.waiting) || player.bySite {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard !player.live else { return }
            // The addresses grow old while a tab waits to be played.
            if asked < .now - 1800, let n = try? await YouTube.shared.report(video.id, who: who) { r = n }
            let told = r
            var from = player.place.seconds
            var last = from
            func send(_ a: Double?, _ b: Double) {
                Task.detached { await YouTube.shared.tell(told, from: a, to: b, who: who) }
            }
            send(nil, from)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let now = player.video?.id == video.id ? player.place.seconds : last
                let leapt = now < last - 1 || now > last + 5
                if leapt || Task.isCancelled || now - from >= 40 {
                    if last > from + 1 { send(from, leapt ? last : now) }
                    from = now
                }
                last = now
            }
        }
    }
    func stop() {
        works.forEach { $0.cancel() }
        talk.stop()
        telling?.cancel()
        counting?.cancel()
        keepDraft()
    }
    func keepDraft() {
        // While an old comment is being changed, the draft is what was begun before it.
        let (draft, to) = editing == nil ? (draft, answering) : before
        if !draft.isEmpty {
            Store.shared.drafts[video.id] = Store.Draft(text: draft, to: to, who: who)
        } else if let stored, Store.shared.drafts[video.id]?.text == stored {  // not what another tab has begun
            Store.shared.drafts[video.id] = nil
        }
    }
    /// What the video itself tells: its title, channel and description.
    private func name() async {
        let r: (video: Video, text: String)
        do {
            let f = try await YouTube.shared.facts(video.id)
            r = (f.video, f.text)
        } catch let s as Soon { r = (s.video, s.text) } catch {
            nameless = true
            christen()
            return
        }
        guard !Task.isCancelled else { return }
        // In a preferred language, if it is translated; both at once, so the title does not change under the eye.
        let (own, t) = await YouTube.shared.translated(video.id, or: r.video.title)
        guard !Task.isCancelled else { return }
        let old = video
        video = r.video
        video.info = old.info
        video.tall = old.tall
        video.title = t?.title ?? own
        player.call(video.title)
        text = t.flatMap { $0.text.isEmpty ? nil : $0.text } ?? r.text
        named = true
        divide()
    }
    private var named = false
    @ObservationIgnored private var nameless = false
    /// A video YouTube does not give: its page still says what it is called and whose it is.
    private func christen() {
        guard nameless, video.title.isEmpty, let p = page, !p.title.isEmpty else { return }
        video.title = p.title
        if let c = p.channel {
            video.channel = c.name
            video.channelID = c.id
        }
        player.call(p.title)
    }
    func retitle() {
        named = false
        offered = []
        works.append(Task { await name() })
        recommend()
    }
    private func read() async {
        do {
            let p: Page
            loading = true
            fault = nil
            do { p = try await YouTube.shared.page(video.id, said: aimed, who: who) } catch Fault.signedOut(let w) {
                Store.shared.lost(w)
                who = nil
                p = try await YouTube.shared.page(video.id, said: aimed, who: nil)
            }
            guard !Task.isCancelled else { return }
            page = p
            liked = p.liked
            disliked = p.disliked
            divide()
            recommend()
            christen()
            if p.going { follow() }
            if p.chat != nil { talk.begin(p, who) }
            if p.chat != nil, !p.replay {
                loading = false
                chatting = true
                return
            }  // a stream that is on has a chat and no comments
            guard let c = p.comments else {
                loading = false
                return
            }
            await fill(c, fresh: true)
            if aimed != nil, !led, comments.contains(where: { $0.linked == true || $0.tail != nil }) {
                chatting = false
                led = true
                due = true
            }
            // nobody has written under the record: what is there is the chat
            if p.replay, ready, comments.isEmpty { chatting = true }
        } catch {
            if !Task.isCancelled {
                fault = (error as? Fault)?.localizedDescription ?? "No connection."
                loading = false
            }
        }
    }
    @ObservationIgnored private var counting: Task<Void, Never>?
    /// While a stream is on, or waited for, the number of those there goes along, as on the site.
    private func follow() {
        counting?.cancel()
        counting = Task { [id = video.id] in
            var key: String?
            var missed = 0
            var waited = false
            while !Task.isCancelled {
                // It has begun: its page says another day now, and has a chat.
                if waited, player.soon == nil {
                    works.append(Task { await read() })
                    return
                }
                waited = player.soon != nil
                // Nobody looks at the number of a tab behind that does not play.
                guard player.playing || Library.all.contains(where: { $0.watching === self }) else {
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                let n = try? await YouTube.shared.watching(id, next: key, who: who)
                guard !Task.isCancelled else { return }
                if let n, !n.views.isEmpty {
                    missed = 0
                    if page?.views != n.views { page?.views = n.views }
                } else {
                    missed += 1
                }
                key = n?.next
                // Without an answer it is asked for ever more seldom, up to every five minutes.
                try? await Task.sleep(for: .seconds(missed > 0 ? min(300, 15 * Double(missed)) : max(5, n?.wait ?? 15)))
            }
        }
    }
    private func ask(_ token: String) async throws -> Comments {
        do { return try await YouTube.shared.comments(token, who: who) } catch Fault.signedOut(let w) {
            Store.shared.lost(w)
            who = nil
            return try await YouTube.shared.comments(token, who: nil)
        }
    }
    @ObservationIgnored private var turn = 0
    private func fill(_ token: String, fresh: Bool, order: String? = nil) async {
        turn += 1
        let mine = turn
        loading = true
        fault = nil
        do {
            let c = try await ask(token)
            guard !Task.isCancelled, mine == turn else { return }
            if let order { sort = order }
            if fresh {
                comments = c.list
                for id in teased { answers[id] = nil }
                teased = []
                for x in c.list {
                    if let t = x.tail {
                        answers[x.id] = t
                        teased.insert(x.id)
                    }
                }
                count = c.count
                if !c.sorts.isEmpty { sorts = c.sorts }
                write = c.write ?? write
            } else {
                let have = Set(comments.map(\.id))
                comments += c.list.filter { !have.contains($0.id) }
            }
            next = c.next
            ready = true
            if chapters.isEmpty { divide() }
        } catch {
            guard !Task.isCancelled, mine == turn else { return }
            let why = (error as? Fault)?.localizedDescription ?? "No connection."
            if order != nil {
                Word.shared.say(why)
            } else {
                fault = why
                if !fresh { next = token }
            }
        }
        loading = false
    }
    /// The other person: the same video, their like and their keys to write with.
    func change(_ p: Person?) {
        guard p != who else { return }
        who = p
        liked = nil
        disliked = nil
        write = nil
        // What was begun stays.
        if editing != nil {
            draft = before.text
            answering = before.to
            before = ("", nil)
            editing = nil
        }
        lost = !draft.isEmpty && (lost || answering != nil)
        answering = nil
        page?.follow = nil
        tell()
        if let page, page.chat != nil { talk.begin(page, who) }  // it is to be written in by this one
        // The likes shown and their keys were the other one's: nothing to press until this one's come.
        func bare(_ l: [Comment]) -> [Comment] {
            l.map {
                var c = $0
                c.liked = false
                c.like = nil
                c.unlike = nil
                c.change = nil
                c.drop = nil
                return c
            }
        }
        comments = bare(comments)
        answers = answers.mapValues(bare)
        works.append(
            Task {
                guard let n = try? await YouTube.shared.page(video.id, said: aimed, who: p), !Task.isCancelled, who == p
                else {
                    return
                }
                liked = n.liked
                disliked = n.disliked
                page?.follow = n.follow
                recommend()
                if let c = n.comments { await fill(c, fresh: true) }
                for c in comments where answers[c.id] != nil { await answers(to: c) }
            })
    }
    /// All that is told about the video asked for anew, in its place; the picture and the scroll stay.
    func afresh() {
        named = false
        offered = []
        works.append(Task { await name() })
        works.append(Task { await read() })
    }
    /// Asks for whatever has not come yet.
    func again() {
        if !named { works.append(Task { await name() }) }
        if comments.isEmpty, talk.lines.isEmpty { works.append(Task { await read() }) } else if fault != nil { more() }
    }
    func more() {
        guard !loading, let n = next else { return }
        next = nil
        works.append(Task { await fill(n, fresh: false) })
    }
    func order(_ n: String) {
        guard let t = sorts.first(where: { $0.name == n })?.token else { return }
        works.append(Task { await fill(t, fresh: true, order: n) })
    }
    func unfold(_ c: Comment) {
        // One answer came with the link: the first press brings the rest of them.
        if teased.remove(c.id) == nil, answers[c.id] != nil {
            withAnimation(Motion.move) { answers[c.id] = nil }
            return
        }
        works.append(Task { await answers(to: c) })
    }
    private func answers(to c: Comment) async {
        guard var token = c.more, asking.insert(c.id).inserted else { return }
        defer { asking.remove(c.id) }
        // YouTube hands answers out by ten; all of them are wanted, up to a sane number.
        var all: [Comment] = []
        for _ in 0..<50 {
            do {
                let r = try await ask(token)
                guard !Task.isCancelled, all.isEmpty || answers[c.id] != nil else { return }  // folded meanwhile
                let first = all.isEmpty
                all += r.list
                withAnimation(first ? Motion.move : nil) { answers[c.id] = all }
                guard let n = r.next else { return }
                token = n
            } catch {
                if !Task.isCancelled { Word.shared.say((error as? Fault)?.localizedDescription ?? "No connection.") }
                return
            }
        }
    }
    private func mark(_ id: String, _ on: Bool) {
        if let i = comments.firstIndex(where: { $0.id == id }) { comments[i].liked = on }
        for (k, l) in answers { if let i = l.firstIndex(where: { $0.id == id }) { answers[k]?[i].liked = on } }
    }
    /// Seen at once, as a video's like.
    func like(_ c: Comment) {
        let on = !c.liked
        guard let who, let key = on ? c.like : c.unlike else { return }
        mark(c.id, on)
        Store.shared.change(
            "The comment was not \(on ? "liked" : "changed").", by: who, talk: true,
            back: { [weak self] in
                if self?.who == who { self?.mark(c.id, !on) }
            }
        ) { try await YouTube.shared.vote(key, who: who) }
    }
    func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let who, let c = editing, !t.isEmpty, !sending {
            rewrite(c, t, who)
            return
        }
        if lost, !t.isEmpty {
            Word.shared.say("Press Reply at the comment again.")
            return
        }
        guard let who, !t.isEmpty, !sending, let key = answering.map(\.answer) ?? write else { return }
        let to = answering
        sending = true
        Store.shared.change("The comment was not sent.", by: who, talk: true, back: { [self] in sending = false }) {
            [self] in
            defer { sending = false }
            try await YouTube.shared.write(t, key, answer: to != nil, who: who)
            withAnimation(Motion.move) {
                if draft.trimmingCharacters(in: .whitespacesAndNewlines) == t {
                    draft = ""
                    Store.shared.drafts[video.id] = nil
                    answering = nil
                }
            }  // what was begun meanwhile stays
            let mine = Comment(
                id: UUID().uuidString, author: who.name, channelID: nil, art: Store.shared.card(who)?.face, text: t,
                when: "now", likes: "", replies: 0, more: nil, answer: nil)
            if let to {
                if answers[to.id] == nil { await answers(to: to) }
                if answers[to.id]?.contains(where: { $0.text == t && $0.when.contains("second") }) != true {
                    answers[to.id, default: []].append(mine)
                }
            } else {
                comments.insert(mine, at: 0)
            }
        }
    }

    // MARK: chapters

    var marking = false  // the list of chapters is open
    /// YouTube's own; or else the time codes of the description, or of a comment, for viewers write them too.
    private(set) var chapters: [Chapter] = []
    private func divide() {
        let c = found()
        if c != chapters {
            chapters = c
            if c.isEmpty { marking = false }
        }
    }
    private func found() -> [Chapter] {
        if let c = page?.chapters, c.count > 1 { return c }
        let long = player.reel?.seconds ?? 0
        let told = Chapter.read(text, least: 2, within: long)
        if !told.isEmpty { return told }
        return comments.lazy.map { Chapter.read($0.text, least: 3, within: long) }.first { !$0.isEmpty } ?? []
    }
}
