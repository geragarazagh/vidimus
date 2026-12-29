import Foundation
import CryptoKit
import NaturalLanguage
// YouTube as this app needs it. The lists, likes and comments of an account go through its own sign-in (Session); the
// picture, search and
// channels are asked as a guest, who gets the full height of a video, while a signed-in web client gets less (measured
// 2026-12-25).

struct Video: Codable, Hashable, Identifiable, Sendable {
    var id: String, title: String
    var channel = "", channelID: String?
    var length = ""  // «50:24»; empty for a stream that is on
    var info = ""  // «1.1M views  11 years ago», as YouTube words it
    var live = false
    var tall: Bool? = nil  // a Short. Optional, as `face`: what was kept before these came has neither
    var face: String? = nil  // the channel's, where the list brings it
    // how much of it was watched, 0 to 1, and where it was left: told only to an account whose history is on
    var seen: Double? = nil, from: Double? = nil
    var link: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }
}
struct Channel: Codable, Hashable, Identifiable, Sendable {
    var id: String, name: String, art: String?, subs: String, handle = "", banner: String? = nil, text = "",
        more: String? = nil
}  // more: the key to About
/// What a channel tells about itself besides the description.
struct About: Sendable {
    struct Link: Hashable, Sendable { var name: String, shown: String, url: URL }
    var links: [Link] = [], facts: [String] = []
}
/// A playlist as a list shows it. `first`: the video it begins with, whose cover stands in where it has none of its
/// own.
struct Deck: Codable, Hashable, Identifiable, Sendable {
    var id: String, name: String, art: String?, count = "", info = "", first: String? = nil, mine = false
}
/// What a channel writes between its videos.
struct Post: Hashable, Identifiable, Sendable {
    var id: String, author: String, channelID: String?, art: String?, text: String, when: String, likes: String,
        pictures: [String] = [], choices: [String] = [], video: Video? = nil
}
enum Item: Hashable, Identifiable, Sendable {
    case video(Video)
    case channel(Channel)
    case deck(Deck)
    case post(Post)
    case day(String)  // day: a heading between the days of the history
    case file(String, Video)  // something of a video on the disk that is not the whole film, by its key (shelf.swift)
    var id: String {
        switch self {
        case .video(let v): v.id
        case .channel(let c): c.id
        case .deck(let d): d.id
        case .post(let p): p.id
        case .day(let d): "day " + d
        case .file(let k, _): k
        }
    }
    var video: Video? { if case .video(let v) = self { v } else { nil } }
    /// The video it is or is of.
    var about: Video? {
        switch self {
        case .video(let v), .file(_, let v): v
        default: nil
        }
    }
}
/// A channel's shelves, in the site's order, each with the site's own number for it.
enum Tab: String, Sendable, CaseIterable {
    case videos, shorts, streams, playlists, posts
    var name: String {
        switch self {
        case .streams: "Streams"
        default: rawValue.capitalized
        }
    }
    fileprivate var title: String { self == .streams ? "Live" : name }
    fileprivate var key: String {
        switch self {
        case .videos: "EgZ2aWRlb3PyBgQKAjoA"
        case .shorts: "EgZzaG9ydHPyBgUKA5oBAA%3D%3D"
        case .streams: "EgdzdHJlYW1z8gYECgJ6AA=="
        case .playlists: "EglwbGF5bGlzdHPyBgQKAkIA"
        case .posts: "EgVwb3N0c_IGBAoCSgA%3D"
        }
    }
}
/// What YouTube says of a row besides the row: `set`, its number in a playlist, by which it is moved and taken out; the
/// keys to «Not interested»,
/// «Don't recommend channel» and «Remove from watch history».
struct Note: Hashable, Sendable { var set: String?, hide: String?, mute: String?, forget: String? }
/// One way to narrow a search, as YouTube offers it for these words; `key` holds the ones already on.
struct Sieve: Hashable, Sendable { var name: String, key: String?, on: Bool }
struct Sieves: Hashable, Sendable { var name: String, all: [Sieve] }
struct Rows: Sendable {
    var items: [Item] = [], next: String? = nil, sorts: [String: String] = [:], head: Channel? = nil,
        title: String? = nil, tabs: Set<Tab> = [], notes: [String: Note] = [:], sieves: [Sieves] = [],
        follow: Follow? = nil, mine = false
}

/// The screens an account has besides its lists.
enum Part: String, Codable, Hashable, Sendable, CaseIterable {
    case home, shorts, history, subscriptions, playlists
    var name: String { rawValue.capitalized }
    fileprivate var page: String {
        switch self {
        case .home: "FEwhat_to_watch"
        case .shorts: ""
        case .history: "FEhistory"
        case .subscriptions: "FEsubscriptions"
        case .playlists: "FEplaylist_aggregation"
        }
    }
}
/// What an account has anything in: only that stands in the sidebar.
struct Has: Codable, Hashable, Sendable {
    struct Channel: Codable, Hashable, Identifiable, Sendable {
        var id: String, name: String, art: String?, fresh = false
    }
    var home = false, shorts = false, history = false
    var records = false  // the watch history is on: YouTube is to be told what is watched
    var follows: [Channel] = [], decks: [Deck] = []
}
/// How an account stands to a channel. The bell: YouTube's three states, each with its key.
struct Follow: Hashable, Sendable {
    struct Bell: Hashable, Sendable { var name: String, key: String, on: Bool }
    var on: Bool, join: String?, leave: String?, bells: [Bell] = []
}

/// One of the sounds a video has: as it was recorded, or a dub.
struct Track: Hashable, Identifiable, Sendable { var id: String, name: String, original: Bool }
struct Caption: Hashable, Sendable { var lang: String, name: String, machine: Bool, url: URL }
/// What it takes to play a video and to tell about it, from one question as a guest.
struct Reel: Sendable {
    var video: Video, text: String, seconds: Double, views: Int, live: Bool, wasLive: Bool
    var list: URL, gain: Float, captions: [Caption], spoken: String?, until: Date
    var tracks: [Track] = []  // empty where there is only one
    var board: Board?  // its little pictures for the timeline; a stream that is on and some old videos have none
    /// The words really said, best those written by hand; a machine's track of another language was never spoken.
    var caption: Caption? {
        let base = { (s: String) in s.split(separator: "-").first.map(String.init) ?? s }
        let lang =
            spoken
            ?? {
                let m = captions.filter(\.machine)
                return m.count == 1 ? m[0].lang : nil
            }()
        guard let lang else { return captions.first { !$0.machine } ?? captions.first }
        let said = captions.filter { base($0.lang) == base(lang) }
        return said.first { !$0.machine } ?? said.first ?? captions.first { !$0.machine }
    }
}
/// YouTube's little pictures of a video, a frame every few seconds, laid out in sheets.
struct Board: Sendable {
    private var url: String, name: String, sign: String
    let wide: Int, high: Int, across: Int, down: Int, count: Int, every: Double
    /// «address|w#h#count#across#down#milliseconds#name#signature|…», from the smallest to the biggest: the biggest is
    /// taken.
    init?(_ spec: String?, long: Double) {
        guard let all = spec?.split(separator: "|").map(String.init), all.count > 1,
            let f = all.last?.split(separator: "#", omittingEmptySubsequences: false).map(String.init), f.count == 8,
            let w = Int(f[0]), let h = Int(f[1]), let n = Int(f[2]), let c = Int(f[3]), let r = Int(f[4]),
            let ms = Double(f[5]), w > 0, h > 0, n > 1, c > 0, r > 0, long > 0
        else { return nil }
        url = all[0].replacing("$L", with: "\(all.count - 2)")
        name = f[6]
        sign = f[7]
        wide = w
        high = h
        count = n
        across = c
        down = r
        every = ms > 0 ? ms / 1000 : long / Double(n)
    }
    func number(at t: Double) -> Int { min(count - 1, max(0, Int(t / every))) }
    func sheet(_ n: Int) -> Int { n / (across * down) }
    var sheets: Int { sheet(count - 1) + 1 }
    func address(_ sheet: Int) -> URL? {
        URL(
            string: url.replacing("$N", with: name.replacing("$M", with: "\(sheet)")) + (url.contains("?") ? "&" : "?")
                + "sigh="
                + (sign.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "$-_.")))
                    ?? sign))
    }
    func place(_ n: Int) -> CGRect {
        let i = n % (across * down)
        return CGRect(x: i % across * wide, y: i / across * high, width: wide, height: high)
    }
}
struct Chapter: Hashable, Sendable {
    var title: String, at: Double
    /// The time codes of a text, a line each, in their order; `least`: fewer than this are only a time mentioned.
    static func read(_ text: String, least: Int, within long: Double) -> [Chapter] {
        var out: [Chapter] = []
        for l in text.split(whereSeparator: \.isNewline) {
            guard let m = l.firstMatch(of: #/(?:^|[^0-9:.])((?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2})(?![0-9:])/#),
                let s = seconds(String(m.1)), long == 0 || Double(s) < long
            else { continue }
            // «0:00 - 1:20 Name» has an end too; brackets, dashes and bullets round the time are no part of the name.
            let name = l.replacing(#/(?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2}/#, with: "\u{0}").replacing(
                #/\s*[(\[{<]?\x{0}[)\]}>]?\s*/#, with: " "
            ).trimmingCharacters(in: .init(charactersIn: "|-–—−:;,.•·*→►▶➡\u{FE0F} \t"))
            if let last = out.last, Double(s) <= last.at {
                if Double(s) == last.at { continue }
                if out.count >= least { break }
                out = []
            }
            out.append(Chapter(title: name, at: Double(s)))
        }
        return out.count >= least ? out : []
    }
}
/// What stands around the video.
struct Page: Sendable {
    var channel: Channel? = nil, date = "", ago = "", views = "", going = false, title = "", likes = "",
        liked: Bool? = nil, disliked: Bool? = nil, follow: Follow? = nil, more: [Video] = [], comments: String? = nil,
        // heat: how much each hundredth is watched again, 0 to 1
        chat: String? = nil, replay = false, chapters: [Chapter] = [], heat: [Double] = []
}
struct Comment: Hashable, Identifiable, Sendable {
    var id: String, author: String, channelID: String?, art: String?, text: String, when: String, likes: String,
        replies: Int, more: String?, answer: String?
    /// `likes` is the count without this person's own like, `likesWith` with it. The two keys, one to like and one to
    /// take it back, come only to who is signed in.
    var liked = false, likesWith = "", like: String? = nil, unlike: String? = nil
    /// Only one's own comment has these: the key to change it, whether it is an answer, and the key to delete it.
    var change: String? = nil, deep = false, drop: String? = nil
    /// Written by the author of the video; pinned by them; given their heart (whose: YouTube's own words, «❤ by
    /// @name»).
    var own = false, pinned = false, loved: String? = nil
    /// Written in none of the preferred languages, and the Mac can put it into one of them.
    var turn: Turn? = nil
    struct Turn: Hashable, Sendable { var from: String, to: String }
}
struct Comments: Sendable {
    var list: [Comment], next: String?, count: String, sorts: [(name: String, token: String)], write: String?
}
/// A line of a stream's chat. `at`: its second of the video, in a past stream; `sent`: when it was written; `gone`:
/// deleted since.
struct Line: Codable, Hashable, Identifiable, Sendable {
    var id: String, author: String, art: String?, text: String, paid: String?, at: Double?,
        signs: [String: String] = [:], channelID: String? = nil, sent: Double? = nil, gone: Bool? = nil
    /// The owner of the channel or one who keeps order there (YouTube's `OWNER`, `MODERATOR`).
    var rank: String? = nil
}
/// `all`: the key to the whole chat, where this is only a choice of YouTube's; `write`: the key to write there; `shut`:
/// why this one may not.
struct Chat: Sendable {
    var lines: [Line] = [], gone: Set<String> = [], banned: Set<String> = [], next: String?, wait = 3.0, all: String?,
        write: String?, most = 200, shut: String?
}

func clock(_ s: Int) -> String {
    s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
func seconds(_ clock: String) -> Int? {
    let p = clock.split(separator: ":").map { Int($0) }
    return (2...3).contains(p.count) && !p.contains(nil) ? p.reduce(0) { $0 * 60 + $1! } : nil
}

/// A stream or a premiere that has not begun: its beginning as YouTube tells it, YouTube's own words for that, and how
/// long to wait before asking again.
struct Soon: Equatable, Sendable {
    var video: Video, text: String, start: Date?, why: String, wait: Double
    /// Rarely while it is far off, as often as the site when it is near or late (15 s), and once it is long overdue
    /// every minute.
    var pause: Double {
        guard let start else { return wait }
        let left = start.timeIntervalSinceNow
        return left < -600 ? max(60, wait) : min(600, max(wait, left - 5))
    }
}
enum Fault: LocalizedError {
    case later(Soon)
    case offline, slow
    case refused(String)
    case changed(String)
    case signedOut(Person)
    case unwell(Int)
    case shut
    /// YouTube's answer has another form than expected; the place in our code tells where to look.
    static func odd(_ f: String = #fileID, _ l: Int = #line) -> Fault { .changed("\(f):\(l)") }
    var mark: String {
        switch self {
        case .later: "not begun"
        case .offline: "offline"
        case .slow: "slow"
        case .refused(let r): "refused: \(r)"
        case .changed(let w): "changed at \(w)"
        case .signedOut(let p): "signed out: \(p.name)"
        case .unwell(let c): "answered \(c)"
        case .shut: "guests refused (403)"
        }
    }
    var errorDescription: String? {
        switch self {
        case .offline: "No connection."
        case .slow: "YouTube did not answer in time."
        case .refused(let why): why
        case .changed: "YouTube has changed, and this version cannot read it."
        case .signedOut(let p): "YouTube does not see \(p.name)’s account."
        case .unwell(let c): "YouTube answered \(c)."
        case .shut: "YouTube is refusing requests from this connection for now."
        case .later(let s): s.why
        }
    }
}

/// A walk through YouTube's JSON: `j["a"]["b"][0].string`; what is missing is simply nil further down.
struct J: @unchecked Sendable {  // @unchecked: parsed JSON, never changed
    let v: Any?
    init(_ v: Any?) { self.v = v }
    subscript(k: String) -> J { J((v as? [String: Any])?[k]) }
    subscript(i: Int) -> J {
        let a = v as? [Any]
        return J(a.flatMap { $0.indices.contains(i) ? $0[i] : nil })
    }
    var there: Bool { v != nil }
    var string: String? { v as? String }
    var number: Double? { (v as? NSNumber)?.doubleValue ?? string.flatMap(Double.init) }
    var array: [J] { (v as? [Any] ?? []).map(J.init) }
    /// The words, in whichever of YouTube's four forms they come.
    var text: String {
        string ?? self["simpleText"].string ?? self["content"].string
            ?? self["runs"].array.compactMap { $0["text"].string }.joined()
    }
    /// Every value under the key, in the order of the page. Lists are walked in order; a renderer sits in one list, so
    /// that is enough.
    func all(_ key: String) -> [J] {
        var out: [J] = []
        func walk(_ x: Any) {
            if let d = x as? [String: Any] {
                if let h = d[key] { out.append(J(h)) }
                for (k, y) in d where k != key { walk(y) }
            } else if let a = x as? [Any] {
                a.forEach(walk)
            }
        }
        if let v { walk(v) }
        return out
    }
    func first(_ key: String) -> J { all(key).first ?? J(nil) }
}

actor YouTube {
    static let shared = YouTube()
    static let siteAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.3 Safari/605.1.15"
    // YouTube's own app for the Vision Pro: the one client that gives a guest a ready HLS list with every height
    // (yt-dlp's finding, measured 2026-12-25).
    static let visionAgent = "com.google.visionos.youtube/1.02 (RealityDevice17,1; U; CPU visionOS 26_5 like Mac OS X)"
    private static let origin = "https://www.youtube.com"
    private let net: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    // MARK: asking

    /// `change`: something is being changed. Such a request goes again only when it surely never left, or a comment
    /// would stand twice.
    private func send(_ r: URLRequest, who: Person? = nil, change: Bool = false) async throws -> Data {
        for last in [false, true] {
            do {
                let (d, resp) = try await net.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 || code == 206 { return d }
                if let who, code == 401 { throw Fault.signedOut(who) }
                // Google's «Sorry…» page: too many questions from one address. Seen on search after some forty in an
                // hour (2026-12-25).
                if code == 403, r.url?.path().contains("youtubei") == true { throw Fault.shut }
                guard code == 429 || code >= 500 else {
                    throw Fault.changed("answer \(code) to \(r.url?.lastPathComponent ?? "")")
                }
                if last || change { throw Fault.unwell(code) }
                try await Task.sleep(for: .seconds(1))
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                // The line drops for a moment now and then: one more try before saying so.
                if last || change, e.code == .timedOut { throw Fault.slow }
                if last
                    || (change
                        && ![.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(
                            e.code))
                {
                    throw Fault.offline
                }
                try await Task.sleep(for: .milliseconds(400))
            } catch let e as NSError where e.domain == NSPOSIXErrorDomain { throw Fault.offline }
        }
        throw Fault.offline
    }
    func get(_ u: URL, range: ClosedRange<Int>? = nil) async throws -> Data {
        var r = URLRequest(url: u)
        r.setValue(Self.visionAgent, forHTTPHeaderField: "User-Agent")
        if let range { r.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range") }
        return try await send(r)
    }

    private var visitor: Task<String, Error>?
    /// The mark YouTube gives a guest; without one it takes the asker for a robot.
    private func guest() async throws -> String {
        if let v = visitor { return try await v.value }
        let t = Task { () -> String in
            let j = try await self.raw(
                "visitor_id", [:], client: Self.web("en"), headers: ["User-Agent": Self.siteAgent])
            guard let v = j["responseContext"]["visitorData"].string else { throw Fault.odd() }
            return v.removingPercentEncoding ?? v
        }
        visitor = t
        do { return try await t.value } catch {
            visitor = nil
            throw error
        }
    }
    private static func web(_ hl: String) -> [String: Any] {
        let day = Date.now.formatted(
            .verbatim(
                "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)", timeZone: .gmt,
                calendar: .init(identifier: .gregorian)))
        return [
            "clientName": "WEB", "clientVersion": "2.\(day).01.00", "hl": hl,
            "gl": Locale.current.region?.identifier ?? "US",
        ]
    }
    private func raw(
        _ end: String, _ body: [String: Any], client: [String: Any], headers: [String: String],
        request: [String: Any] = [:], who: Person? = nil, change: Bool = false
    ) async throws -> J {
        var r = URLRequest(url: URL(string: "\(Self.origin)/youtubei/v1/\(end)?prettyPrint=false")!)
        r.httpMethod = "POST"
        for (k, v) in headers.merging(
            ["Content-Type": "application/json", "Origin": Self.origin, "X-Origin": Self.origin],
            uniquingKeysWith: { a, _ in a })
        { r.setValue(v, forHTTPHeaderField: k) }
        var b = body
        b["context"] = ["client": client, "user": [:], "request": request] as [String: Any]
        r.httpBody = try JSONSerialization.data(withJSONObject: b)
        let d = try await send(r, who: who, change: change)
        guard let o = try? JSONSerialization.jsonObject(with: d) else { throw Fault.odd() }
        return J(o)
    }

    // YouTube answers a change with this token; sent back with the next request it makes sure the change is seen there
    // (measured in Canticum).
    private var jars: [Person: (String, Date)] = [:]
    private func ask(_ end: String, _ body: [String: Any], who: Person?, hl: String = "en", change: Bool = false)
        async throws -> J
    {
        #if CHECK
            if let a = Stub.answer(end, body) { return a }
            let who = Stub.folder == nil ? who : nil
        #endif
        guard let who else {
            var c = Self.web(hl)
            let v = try await guest()
            c["visitorData"] = v
            return try await raw(end, body, client: c, headers: ["User-Agent": Self.siteAgent, "X-Goog-Visitor-Id": v])
        }
        let mine = try Self.signed(who)
        var request: [String: Any] = [:]
        if let (t, until) = jars[who], until > .now {
            request["consistencyTokenJars"] = [["encryptedTokenJarContents": t, "expirationSeconds": "600"]]
        }
        let j = try await raw(
            end, body, client: Self.web(hl), headers: mine.merging(["User-Agent": Self.siteAgent]) { a, _ in a },
            request: request, who: who, change: change)
        // A dead session is answered as a stranger is, with no error; only this mark tells.
        let seen = j["responseContext"]["serviceTrackingParams"].array.flatMap { $0["params"].array }.first {
            $0["key"].string == "logged_in"
        }?["value"].string
        if seen == "0" { throw Fault.signedOut(who) }
        let fresh = j["responseContext"]["consistencyTokenJar"]
        if let t = fresh["encryptedTokenJarContents"].string {
            jars[who] = (t, .now + (fresh["expirationSeconds"].number ?? 600))
        }
        return j
    }
    /// What makes a request one of this account's.
    private static func signed(_ who: Person) throws -> [String: String] {
        guard let c = Session.read(who), let sid = c["__Secure-3PAPISID"] else { throw Fault.signedOut(who) }
        // nosemgrep (the form of YouTube's own request, nothing is protected by it)
        let now = Int(Date.now.timeIntervalSince1970)
        let hash = Insecure.SHA1.hash(data: Data("\(now) \(sid) \(origin)".utf8)).map { String(format: "%02x", $0) }
            .joined()
        return [
            "Cookie": c.map { "\($0)=\($1)" }.joined(separator: "; "), "X-Goog-AuthUser": "0",
            "Authorization": "SAPISIDHASH \(now)_\(hash)",
        ].merging(who.page) { $1 }
    }
    /// The account's name for the others and its picture.
    func account(_ who: Person) async throws -> Person.Card {
        let h = try await ask("account/account_menu", [:], who: who).first("activeAccountHeaderRenderer")
        guard h.there else { throw Fault.signedOut(who) }
        let n = h["channelHandle"].text
        return Person.Card(
            id: who.id, name: h["accountName"].text, handle: n.isEmpty ? h["accountName"].text : n,
            face: Self.art(h["accountPhoto"])?.replacing(#/=s[0-9]+/#, with: "=s176"))
    }

    /// The channels of a Google account: its own and those it runs, each with the number that goes with every request
    /// (its own has none).
    func channels(_ who: Person) async throws -> [Person.Card] {
        try await ask(
            "account/accounts_list",
            ["requestType": "ACCOUNTS_LIST_REQUEST_TYPE_CHANNEL_SWITCHER", "callCircumstance": "SWITCHING_USERS_FULL"],
            who: who
        ).all("accountItemRenderer").filter { $0["isDisabled"].v as? Bool != true }.map(Self.card)
    }
    static func card(_ i: J) -> Person.Card {
        let n = i["channelHandle"].text
        let name = i["accountName"].text
        return Person.Card(
            id: "", name: name, handle: n.isEmpty ? name : n,
            face: Self.art(i["accountPhoto"])?.replacing(#/=s[0-9]+/#, with: "=s176"),
            page: i.all("pageIdToken").first?["pageId"].string)
    }

    // MARK: a video

    private var reels: [String: Reel] = [:], asking: [String: Task<Reel, Error>] = [:]
    func reel(_ id: String, fresh: Bool = false) async throws -> Reel {
        if !fresh, let r = reels[id], r.until > .now { return r }
        if !fresh, isShut { throw Fault.shut }
        if let a = asking[id] { return try await a.value }
        let t = Task { try await self.askReel(id) }
        asking[id] = t
        defer { asking[id] = nil }
        let r = try await t.value
        reels[id] = r
        return r
    }
    static func gain(_ loud: Double) -> Float { Float(min(1, pow(10, -(loud + 14) / 20))) }
    private func askReel(_ id: String) async throws -> Reel {
        var j = J(nil)
        for last in [false, true] {
            let v = try await guest()
            j = try await raw(
                "player", ["videoId": id, "contentCheckOk": true, "racyCheckOk": true],
                client: [
                    "clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple",
                    "deviceModel": "RealityDevice17,1", "userAgent": Self.visionAgent, "osName": "visionOS",
                    "osVersion": "26.5.23O471", "hl": "en", "visitorData": v,
                ],
                headers: ["User-Agent": Self.visionAgent, "X-Goog-Visitor-Id": v])
            // «Sign in to confirm you're not a bot» is about the guest, not the video: a new guest is asked once.
            if j["videoDetails"].there || last { break }
            visitor = nil
        }
        // To a new guest as well: then it is about this connection, and no guest gets a video for some time
        // (2026-12-26, after a morning of tests).
        if !j["videoDetails"].there, j["playabilityStatus"]["status"].string == "LOGIN_REQUIRED",
            j["playabilityStatus"]["reason"].string?.contains("bot") == true
        {
            shutAt = .now
            throw Fault.shut
        }
        shutAt = .distantPast
        return try made(j, id)
    }
    private var shutAt = Date.distantPast
    /// YouTube has just shut the guest out: nothing is asked ahead, it would only last longer.
    var isShut: Bool { shutAt > .now - 600 }
    /// What a video tells of itself, its description and its subtitles, without the video. While the guest is shut out
    /// it comes through a sign-in; the
    /// video itself does not: its pieces are answered with 403 there, the puzzle solved or not (measured 2026-12-26).
    func facts(_ id: String) async throws -> Reel {
        if let r = reels[id], r.until > .now { return r }
        if !isShut { do { return try await reel(id) } catch Fault.shut {} }
        for p in Person.all where Session.read(p) != nil {
            do { return try await known(id, p) } catch Fault.signedOut {}
        }
        throw Fault.shut
    }
    /// The same through one person's sign-in; its `list` leads nowhere.
    func known(_ id: String, _ p: Person) async throws -> Reel {
        try made(
            try await ask("player", ["videoId": id, "contentCheckOk": true, "racyCheckOk": true], who: p), id,
            silent: true)
    }
    /// `silent`: only its words are wanted, so an answer without the video will do.
    private func made(_ j: J, _ id: String, silent: Bool = false) throws -> Reel {
        let d = j["videoDetails"]
        let state = j["playabilityStatus"]
        if state["status"].string == "LIVE_STREAM_OFFLINE" {
            let s = state["liveStreamability"]["liveStreamabilityRenderer"]
            let slate = s["offlineSlate"]["liveStreamOfflineSlateRenderer"]
            throw Fault.later(
                Soon(
                    video: Video(
                        id: id, title: d["title"].text, channel: d["author"].text, channelID: d["channelId"].string),
                    text: d["shortDescription"].text,
                    start: slate["scheduledStartTime"].number.map(Date.init(timeIntervalSince1970:)),
                    why: state["reason"].string ?? slate["mainText"].text,
                    wait: max(10, (s["pollDelayMs"].number ?? 15000) / 1000)))
        }
        guard state["status"].string == "OK" else {
            throw Fault.refused(
                state["reason"].string ?? state["messages"][0].string ?? "YouTube does not play this video.")
        }
        guard
            let list = j["streamingData"]["hlsManifestUrl"].string.flatMap(URL.init(string:))
                ?? (silent ? URL(string: "about:blank") : nil)
        else { throw Fault.odd() }
        let live = d["isLive"].v as? Bool == true
        let length = d["lengthSeconds"].number ?? 0
        let captions = j["captions"]["playerCaptionsTracklistRenderer"]["captionTracks"].array.compactMap {
            t -> Caption? in
            guard let u = t["baseUrl"].string.flatMap(URL.init(string:)), let l = t["languageCode"].string else {
                return nil
            }
            return Caption(lang: l, name: t["name"].text, machine: t["kind"].string == "asr", url: u)
        }
        let spoken = j["streamingData"]["adaptiveFormats"].array.map { $0["audioTrack"] }.first {
            $0["displayName"].string?.hasSuffix("original") == true
        }?["id"].string?.split(separator: ".").first.map(String.init)
        // The recorded one first, then by name, as on the site.
        var tracks: [Track] = []
        for a in j["streamingData"]["adaptiveFormats"].array.map({ $0["audioTrack"] }) {
            guard let i = a["id"].string, let n = a["displayName"].string, !tracks.contains(where: { $0.id == i })
            else { continue }
            let own = n.hasSuffix(" original")
            tracks.append(Track(id: i, name: own ? n.dropLast(9) + " (Original)" : n, original: own))
        }
        tracks.sort { ($0.original ? 0 : 1, $0.name) < ($1.original ? 0 : 1, $1.name) }
        // YouTube only ever turns a loud video down to its level of -14, never a quiet one up.
        let loud = j["playerConfig"]["audioConfig"]["perceptualLoudnessDb"].number ?? -14
        let video = Video(
            id: id, title: d["title"].text, channel: d["author"].text, channelID: d["channelId"].string,
            length: live ? "" : clock(Int(length)), live: live)
        return Reel(
            video: video, text: d["shortDescription"].text, seconds: length, views: Int(d["viewCount"].number ?? 0),
            live: live, wasLive: d["isLiveContent"].v as? Bool == true,
            list: list, gain: Self.gain(loud), captions: captions, spoken: spoken,
            until: .now + (j["streamingData"]["expiresInSeconds"].number ?? 3600) - 600,
            tracks: tracks.count > 1 ? tracks : [],
            board: live ? nil : Board(j["storyboards"]["playerStoryboardSpecRenderer"]["spec"].string, long: length))
    }

    /// Everybody sees the beginning, so it is always the highest and all the rest lies flat beside it: the measure is
    /// what comes after it.
    static func hills(_ l: [Double]) -> [Double] {
        guard l.count > 20, let top = l.dropFirst(l.count / 20).max(), let low = l.min(), top > low else { return [] }
        return l.map { 0.12 + 0.88 * min(1, max(0, ($0 - low) / (top - low))) }
    }
    func page(_ id: String, who: Person?) async throws -> Page {
        let j = try await ask("next", ["videoId": id], who: who)
        let main = j.first("videoPrimaryInfoRenderer")
        let owner = j.first("videoOwnerRenderer")
        // a video that is gone has none either; the player says so, and this is not shown then
        guard main.there else { throw Fault.odd() }
        var p = Page()
        if let c = owner["navigationEndpoint"]["browseEndpoint"]["browseId"].string {
            p.channel = Channel(
                id: c, name: owner["title"].text, art: Self.art(owner["thumbnail"]),
                subs: owner["subscriberCountText"].text)
        }
        p.date = main["dateText"].text
        p.title = main["title"].text
        // «8 months ago», also out of «Streamed 8 months ago»; a stream that is on says it in the date itself.
        if let m = main["relativeDateText"].text.firstMatch(of: #/[0-9]+ [a-z]+ ago$/#), !p.date.hasSuffix(m.output) {
            p.ago = String(m.output)
        }
        p.views = main["viewCount"]["videoViewCountRenderer"]["viewCount"].text
        p.going = main["viewCount"]["videoViewCountRenderer"]["isLive"].v as? Bool == true
        p.likes = j.all("factoidRenderer").first { $0["label"].text.hasPrefix("Like") }?["value"].text ?? ""
        // The page has a second such state, of the summary under the video: the video's own key begins with its number.
        if who != nil {
            let mark = Data([0x12, 0x0B] + Array(id.utf8)).base64EncodedString().prefix(17).replacing("+", with: "-")
                .replacing("/", with: "_")
            let all = j.all("likeStatusEntity")
            let s = (all.first { $0["key"].string?.hasPrefix(mark) == true } ?? all.first ?? J(nil))["likeStatus"]
                .string
            p.liked = s == "LIKE"
            p.disliked = s == "DISLIKE"
        }
        p.follow = Self.follow(j)
        p.more = j["contents"]["twoColumnWatchNextResults"]["secondaryResults"].all("lockupViewModel").compactMap {
            item(J(["lockupViewModel": $0.v as Any]))?.video
        }
        // The side panels hold a second list of comments that begins at its second page.
        p.comments =
            j["contents"]["twoColumnWatchNextResults"]["results"].all("itemSectionRenderer").first {
                $0["sectionIdentifier"].string == "comment-item-section"
            }?.first("continuationCommand")["token"].string
        let chat = j.first("liveChatRenderer")
        p.replay = chat["isReplay"].v as? Bool == true
        p.chat = chat["continuations"].first("continuation").string
        var seen: Set<Double> = []
        p.chapters = j.all("macroMarkersListItemRenderer").compactMap { m in
            guard
                let s = m["onTap"]["watchEndpoint"]["startTimeSeconds"].number
                    ?? seconds(m["timeDescription"].text).map(Double.init),
                m["onTap"]["watchEndpoint"]["videoId"].string ?? id == id, seen.insert(s).inserted
            else { return nil }
            return Chapter(title: m["title"].text, at: s)
        }.sorted { $0.at < $1.at }
        p.heat = Self.hills(
            j.all("markersList").first { $0["markerType"].string == "MARKER_TYPE_HEATMAP" }?["markers"].array.compactMap
            { $0["intensityScoreNormalized"].number } ?? [])
        return p
    }

    /// How many watch a stream now, or wait for it, in YouTube's words. The site asks so every five seconds while the
    /// page is open (read off it 2026-12-29);
    /// `next` is the key to go on asking with.
    func watching(_ id: String, next: String?, who: Person?) async throws -> (
        views: String, next: String?, wait: Double
    ) {
        let j = try await ask("updated_metadata", next.map { ["continuation": $0] } ?? ["videoId": id], who: who)
        let t = j["continuation"]["timedContinuationData"]
        // Under a sign-in it comes as the one, to a guest as the other.
        let n = j.first("viewCountEntity")["viewCount"].text
        return (
            n.isEmpty ? j.first("updateViewershipAction").first("videoViewCountRenderer")["viewCount"].text : n,
            t["continuation"].string, (t["timeoutMs"].number ?? 5000) / 1000
        )
    }

    // MARK: the whole files, for a download

    /// One of the files a video lies in at YouTube: a picture without sound, or a sound. `height`: as YouTube names the
    /// quality; a wide film of «1080p» has fewer lines. `seconds`: AVFoundation reads twice the length of these.
    struct Whole: Hashable, Sendable {
        enum Form: String, Sendable { case h264, vp9, av1, aac, opus }
        var tag: Int, form: Form, height: Int, rate: Int, bits: Int, size: Int, seconds: Double, bright: Bool, url: URL,
            head: Int, index: ClosedRange<Int>
        var track: Track?  // whose sound, where there is more than one
        // as a list for the player names them; `loud`: this sound's own loudness
        var codec = "", wide = 0, high = 0, loud: Double?
    }
    private static let tellyAgent =
        "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1"
    private static let cobalt = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version"
    private var solving: [String: Task<Solver, Error>] = [:]
    private func solver(_ form: String, fresh: Bool) async throws -> Solver {
        // YouTube changes its player every few days; one of today does.
        if !fresh, let s = solving[form], let r = try? await s.value, r.made > .now - 6 * 3600 { return r }
        let t = Task { try await Solver.make(form) { u in try await self.get(u) } }
        solving[form] = t
        do { return try await t.value } catch {
            solving[form] = nil
            throw error
        }
    }
    /// Asked as YouTube's app for televisions, as yt-dlp does it: to that one a guest's files are given whole. The same
    /// files asked as the client the
    /// picture is played by give their first megabyte and then 403 (measured 2026-12-27).
    func wholes(_ id: String) async throws -> [Whole] {
        do { return try await wholes(id, fresh: false) } catch let e as Fault {
            if case .changed = e { return try await wholes(id, fresh: true) }
            throw e
        }
    }
    private func wholes(_ id: String, fresh: Bool) async throws -> [Whole] {
        do { return try await wholes(id, fresh: fresh, who: nil) } catch let e as Fault {
            // A guest is shut out for a while, or the video is for grown-ups: an account may still have it.
            guard case .refused = e else { throw e }
            for p in Person.all where Session.read(p) != nil {
                if let l = try? await wholes(id, fresh: false, who: p) { return l }
            }
            throw e
        }
    }
    func wholes(_ id: String, fresh: Bool = false, who: Person?) async throws -> [Whole] {
        // A signed-in television is told by the numbers of another build of the player (yt-dlp's `tv_downgraded`): by
        // the usual ones it hears
        // «The page needs to be reloaded».
        let s = try await solver(who == nil ? "player_ias" : "player_ias_tcl", fresh: fresh)
        let v = who == nil ? try await guest() : ""
        let telly: [String: Any] = [
            "clientName": "TVHTML5", "clientVersion": "5.20260707", "userAgent": Self.cobalt, "hl": "en",
        ]
        let client: [String: Any] =
            who != nil
            ? telly
            : [
                "clientName": "TVHTML5", "clientVersion": "5.20260707", "deviceMake": "Samsung",
                "deviceModel": "UKS9800", "userAgent": Self.tellyAgent, "osName": "Tizen", "osVersion": "2.4.0",
                "hl": "en", "visitorData": v,
            ]
        let j = try await raw(
            "player",
            [
                "videoId": id, "contentCheckOk": true, "racyCheckOk": true,
                "playbackContext": [
                    "contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": s.stamp]
                ],
            ], client: client,
            headers: try who.map { try Self.signed($0).merging(["User-Agent": Self.cobalt]) { a, _ in a } } ?? [
                "User-Agent": Self.tellyAgent, "X-Goog-Visitor-Id": v,
            ], who: who)
        guard j["playabilityStatus"]["status"].string == "OK" else {
            throw Fault.refused(j["playabilityStatus"]["reason"].string ?? "YouTube does not give this video.")
        }
        var out: [Whole] = []
        for f in j["streamingData"]["adaptiveFormats"].array {
            func span(_ k: String) -> ClosedRange<Int>? {
                guard let a = f[k]["start"].number, let b = f[k]["end"].number, b >= a else { return nil }
                return Int(a)...Int(b)
            }
            guard let m = f["mimeType"].string,
                let form: Whole.Form = m.contains("av01")
                    ? .av1
                    : m.contains("avc1")
                        ? .h264
                        : m.contains("vp9") || m.contains("vp09")
                            ? .vp9 : m.contains("mp4a") ? .aac : m.contains("opus") ? .opus : nil,
                let tag = f["itag"].number, let size = f["contentLength"].number, let head = span("initRange"),
                let index = span("indexRange"), f["isDrc"].v as? Bool != true, let url = try await open(f, s)
            else { continue }
            let a = f["audioTrack"]
            let n = a["displayName"].string ?? ""
            let own = n.hasSuffix(" original")
            out.append(
                Whole(
                    tag: Int(tag), form: form,
                    height: f["qualityLabel"].string?.prefixMatch(of: #/[0-9]+/#).flatMap { Int($0.output) }
                        ?? Int(min(f["width"].number ?? 0, f["height"].number ?? 0)), rate: Int(f["fps"].number ?? 0),
                    bits: Int(f["bitrate"].number ?? 0), size: Int(size),
                    seconds: (f["approxDurationMs"].number ?? 0) / 1000,
                    bright: f["colorInfo"]["transferCharacteristics"].string?.contains("BT709") == false, url: url,
                    head: head.upperBound + 1, index: index,
                    track: a["id"].string.map { Track(id: $0, name: own ? String(n.dropLast(9)) : n, original: own) },
                    codec: m.firstMatch(of: #/codecs="([^"]+)"/#).map { String($0.output.1) } ?? "",
                    wide: Int(f["width"].number ?? 0), high: Int(f["height"].number ?? 0),
                    loud: f["trackAbsoluteLoudnessLkfs"].number))
        }
        guard !out.isEmpty else { throw Fault.odd() }
        return out
    }
    /// What a guest is not given, to be played all the same: the words from the account's own answer, the picture from
    /// the files a signed-in television is
    /// given, open at once (measured 2026-12-29: the first picture after 0.5 s, by YouTube's own page 2.6 to 3.0). The
    /// first account that is given it.
    /// nil: none is, or it is a stream that is on, which has no files.
    func lent(_ id: String, _ under: [Person]) async throws -> (reel: Reel, list: Playlist)? {
        for p in under where Session.read(p) != nil {
            async let files = files(id, p)
            let r: Reel
            do { r = try await known(id, p) } catch {
                if case .later? = error as? Fault { throw error }
                continue
            }
            if r.live { return nil }
            if let f = try? await files, let l = try? Playlist(f, id) { return (r, l) }
        }
        return nil
    }
    private func files(_ id: String, _ p: Person) async throws -> [Whole] {
        do { return try await wholes(id, who: p) } catch let e as Fault {
            if case .changed = e { return try await wholes(id, fresh: true, who: p) }
            throw e
        }
    }
    /// The address with both puzzles answered.
    private func open(_ f: J, _ s: Solver) async throws -> URL? {
        var address = f["url"].string
        var extra: [URLQueryItem] = []
        if address == nil, let c = f["signatureCipher"].string {
            var q = URLComponents()
            q.percentEncodedQuery = c.replacing("+", with: "%20")
            func v(_ k: String) -> String? { q.queryItems?.first { $0.name == k }?.value }
            guard let u = v("url"), let sig = v("s"), let done = await s.solve("sig", sig) else { throw Fault.odd() }
            address = u
            extra = [URLQueryItem(name: v("sp") ?? "signature", value: done)]
        }
        guard let address, var u = URLComponents(string: address) else { return nil }
        var items = u.queryItems ?? []
        if let i = items.firstIndex(where: { $0.name == "n" }), let n = items[i].value {
            guard let done = await s.solve("n", n) else { throw Fault.odd() }
            items[i].value = done
        }
        u.queryItems = items + extra
        return u.url
    }

    // MARK: comments and chat

    func comments(_ token: String, who: Person?) async throws -> Comments {
        let j = try await ask("next", ["continuation": token], who: who)
        var facts: [String: J] = [:]
        var tools: [String: J] = [:]
        var states: [String: String] = [:]
        var hearts: Set<String> = []
        for m in j["frameworkUpdates"]["entityBatchUpdate"]["mutations"].array {
            let p = m["payload"]
            guard let k = m["entityKey"].string else { continue }
            if p["commentEntityPayload"].there { facts[k] = p["commentEntityPayload"] }
            if p["engagementToolbarSurfaceEntityPayload"].there {
                tools[k] = p["engagementToolbarSurfaceEntityPayload"]
            }
            if let s = p["engagementToolbarStateEntityPayload"]["likeState"].string { states[k] = s }
            if p["engagementToolbarStateEntityPayload"]["heartState"].string?.hasPrefix("TOOLBAR_HEART_STATE_HEARTED")
                == true
            {
                hearts.insert(k)
            }
        }
        var list: [Comment] = []
        var next: String?
        for i in (j["onResponseReceivedEndpoints"].array + j["onResponseReceivedActions"].array).flatMap({
            ($0["appendContinuationItemsAction"].there
                ? $0["appendContinuationItemsAction"] : $0["reloadContinuationItemsCommand"])["continuationItems"].array
        }) {
            if i["continuationItemRenderer"].there {
                next = i.all("continuationCommand").compactMap { $0["token"].string }.last
                continue
            }
            let thread = i["commentThreadRenderer"]
            let row = (thread.there ? thread : i)["commentViewModel"]
            let view = row["commentViewModel"].there ? row["commentViewModel"] : row
            guard let k = view["commentKey"].string, let c = facts[k], let id = c["properties"]["commentId"].string
            else { continue }
            let tool = view["toolbarSurfaceKey"].string.flatMap { tools[$0] }
            let menu = tool?["menuCommand"].first("menuRenderer")
            func key(_ n: String) -> String? {
                tool?[n]["innertubeCommand"]["performCommentActionEndpoint"]["action"].string
            }
            list.append(
                Comment(
                    id: id, author: c["author"]["displayName"].text, channelID: c["author"]["channelId"].string,
                    art: c["author"]["avatarThumbnailUrl"].string, text: c["properties"]["content"].text,
                    when: c["properties"]["publishedTime"].text,
                    likes: c["toolbar"]["likeCountNotliked"].text.trimmingCharacters(in: .whitespaces),
                    replies: Int(c["toolbar"]["replyCount"].text) ?? 0,
                    more: thread["replies"].all("continuationCommand").first?["token"].string,
                    answer: tool?.all("createReplyParams").first?.string,
                    liked: view["toolbarStateKey"].string.flatMap { states[$0] } == "TOOLBAR_LIKE_STATE_LIKED",
                    likesWith: c["toolbar"]["likeCountLiked"].text.trimmingCharacters(in: .whitespaces),
                    like: key("likeCommand"), unlike: key("unlikeCommand"),
                    change: menu?.first("updateCommentParams").string ?? menu?.first("updateReplyParams").string,
                    deep: menu?.first("updateReplyParams").there == true,
                    drop: menu?["items"].array.first { $0.first("iconType").string == "DELETE" }?.first(
                        "performCommentActionEndpoint")["action"].string,
                    own: c["author"]["isCreator"].v as? Bool == true, pinned: view["pinnedText"].there,
                    loved: view["toolbarStateKey"].string.map(hearts.contains) == true
                        ? c["toolbar"]["heartActiveTooltip"].string ?? "❤" : nil))
        }
        let tongues = list.map { Interpreter.spoken($0.text) }
        var ways: [String: Comment.Turn] = [:]
        for l in Set(tongues.compactMap(\.self))
        where !Choice.languages.contains(where: { Tongue.base($0) == Tongue.base(l) }) {
            for to in Choice.languages where await Interpreter.knows(l, to) != nil {
                ways[l] = Comment.Turn(from: l, to: to)
                break
            }
        }
        for (i, l) in tongues.enumerated() { list[i].turn = l.flatMap { ways[$0] } }
        let head = j.first("commentsHeaderRenderer")
        let sorts = head["sortMenu"].first("subMenuItems").array.compactMap { s in
            s["serviceEndpoint"]["continuationCommand"]["token"].string.map { (name: s["title"].text, token: $0) }
        }
        return Comments(
            list: list, next: next, count: head["countText"]["runs"][0]["text"].string ?? "", sorts: sorts,
            write: head.all("createCommentParams").first?.string)
    }
    func write(_ text: String, _ params: String, answer: Bool, who: Person) async throws {
        let j = try await ask(
            answer ? "comment/create_comment_reply" : "comment/create_comment",
            ["commentText": text, answer ? "createReplyParams" : "createCommentParams": params], who: who, change: true)
        let s = j.first("actionResult")["status"].string
        guard s == nil || s == "STATUS_SUCCEEDED" else { throw Fault.refused("YouTube did not take the comment.") }
    }
    func rewrite(_ text: String, _ key: String, deep: Bool, who: Person) async throws {
        let j = try await ask(
            deep ? "comment/update_comment_reply" : "comment/update_comment",
            deep ? ["updateReplyParams": key, "replyText": text] : ["updateCommentParams": key, "commentText": text],
            who: who, change: true)
        let s = j.first("actionResult")["status"].string
        guard s == nil || s == "STATUS_SUCCEEDED" else { throw Fault.refused("YouTube did not take the change.") }
    }
    /// `key`: the comment's own, `like`, `unlike` or `drop`.
    func vote(_ key: String, who: Person) async throws {
        let j = try await ask("comment/perform_comment_action", ["actions": [key]], who: who, change: true)
        guard j["actionResults"][0]["status"].string == "STATUS_SUCCEEDED" else {
            throw Fault.refused("YouTube did not take it.")
        }
    }
    /// `at`: the place in a past stream; its chat comes in pieces of the time that follows.
    func chat(_ token: String, at: Double?, who: Person? = nil) async throws -> Chat {
        var b: [String: Any] = ["continuation": token]
        if let at { b["currentPlayerState"] = ["playerOffsetMs": String(Int(at * 1000))] }
        let j = try await ask("live_chat/get_live_chat" + (at == nil ? "" : "_replay"), b, who: who)[
            "continuationContents"]["liveChatContinuation"]
        var c = Chat()
        for a in j["actions"].array {
            let r = a["replayChatItemAction"]
            if r.there {
                for x in r["actions"].array { Self.take(x, (r["videoOffsetTimeMsec"].number ?? 0) / 1000, into: &c) }
            } else {
                Self.take(a, nil, into: &c)
            }
        }
        let k = j["continuations"][0]
        let n =
            [
                "invalidationContinuationData", "timedContinuationData", "liveChatReplayContinuationData",
                "reloadContinuationData",
            ].lazy.map { k[$0] }.first(where: \.there) ?? J(nil)
        c.next = n["continuation"].string
        c.wait = min(5, max(1, (n["timeoutMs"].number ?? 3000) / 1000))
        // «Top chat», which YouTube begins with, leaves out what it takes for unimportant; the second line of its menu
        // is the whole of it. The key in the
        // video's own page is a short one the server refuses (400), so it is taken from the chat's first answer
        // (measured 2026-12-27).
        let kinds = j["header"].first("subMenuItems").array
        if kinds.count > 1, kinds[1]["selected"].v as? Bool != true {
            c.all = kinds[1]["continuation"]["reloadContinuationData"]["continuation"].string
        }
        let field = j["actionPanel"]
        c.write = field["liveChatMessageInputRenderer"].first("sendLiveChatMessageEndpoint")["params"].string
        c.most = Int(field.first("maxCharacterLimit").number ?? 200)
        let shut = field["liveChatRestrictedParticipationRenderer"]["message"].text
        c.shut = shut.isEmpty ? nil : shut
        return c
    }
    /// One thing that happened in a chat. What YouTube takes back stays here, marked; what it held for a check and let
    /// through later comes as
    /// a replacement of an empty place.
    private static func take(_ a: J, _ at: Double?, into c: inout Chat) {
        if let id = a["removeChatItemAction"]["targetItemId"].string
            ?? a["markChatItemAsDeletedAction"]["targetItemId"].string
        {
            c.gone.insert(id)
            return
        }
        if let id = a["removeChatItemByAuthorAction"]["externalChannelId"].string
            ?? a["markChatItemsByAuthorAsDeletedAction"]["externalChannelId"].string
        {
            c.banned.insert(id)
            return
        }
        let i =
            a["addChatItemAction"]["item"].there
            ? a["addChatItemAction"]["item"] : a["replaceChatItemAction"]["replacementItem"]
        if let l = line(i, at) { c.lines.append(l) }
    }
    private static func line(_ i: J, _ at: Double?) -> Line? {
        let paid = i["liveChatPaidMessageRenderer"]
        let sticker = i["liveChatPaidStickerRenderer"]
        let member = i["liveChatMembershipItemRenderer"]
        let gift = i["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"]
        let given = i["liveChatSponsorshipsGiftRedemptionAnnouncementRenderer"]
        guard let m = [i["liveChatTextMessageRenderer"], paid, sticker, member, gift, given].first(where: \.there),
            let id = m["id"].string
        else { return nil }
        // YouTube's own little pictures come as a name between colons and an address.
        var signs: [String: String] = [:]
        func words(_ j: J) -> String {
            guard case let r = j["runs"].array, !r.isEmpty else { return j.text }
            return r.map { r -> String in
                if let t = r["text"].string { return t }
                let e = r["emoji"]
                guard e["isCustomEmoji"].v as? Bool == true else { return e["emojiId"].string ?? "" }
                let n = e["shortcuts"][0].string ?? ""
                if let u = art(e["image"]) { signs[n] = u }
                return n
            }.joined()
        }
        let head = gift["header"]["liveChatSponsorshipsHeaderRenderer"]
        let who = head.there ? head : m
        let said = [
            words(member["headerPrimaryText"]), words(member["headerSubtext"]), words(head["primaryText"]),
            sticker["sticker"]["accessibility"]["accessibilityData"]["label"].string ?? "", words(m["message"]),
        ].filter { !$0.isEmpty }.joined(separator: "  ")
        let sum =
            paid["purchaseAmountText"].there ? paid["purchaseAmountText"].text : sticker["purchaseAmountText"].text
        guard !said.isEmpty || !sum.isEmpty else { return nil }
        return Line(
            id: id, author: who["authorName"].text, art: art(who["authorPhoto"]), text: said,
            paid: sum.isEmpty ? nil : sum, at: at, signs: signs,
            channelID: m["authorExternalChannelId"].string, sent: m["timestampUsec"].number.map { $0 / 1e6 },
            rank: who["authorBadges"].array.lazy.compactMap {
                $0["liveChatAuthorBadgeRenderer"]["icon"]["iconType"].string
            }.first { ["OWNER", "MODERATOR"].contains($0) })
    }
    /// Into the chat of a stream that is on, for everybody to see. What YouTube took comes back as a line.
    func say(_ text: String, _ params: String, who: Person) async throws -> Line? {
        let j = try await ask(
            "live_chat/send_message",
            [
                "params": params, "clientMessageId": UUID().uuidString,
                "richMessage": ["textSegments": [["text": text]]],
            ], who: who, change: true)
        if let l = j["actions"].array.lazy.compactMap({ Self.line($0["addChatItemAction"]["item"], nil) }).first {
            return l
        }
        let e = j["errorMessage"]
        let why = [e.first("errorText"), e.first("editMessageText"), e.first("message"), e].map(\.text).first {
            !$0.isEmpty
        }
        if e.there { throw Fault.refused(why ?? "YouTube did not take the message.") }
        return nil
    }

    // MARK: lists

    enum List: Hashable, Codable, Sendable {
        case later, liked
        case other(String)
        var id: String {
            switch self {
            case .later: "WL"
            case .liked: "LL"
            case .other(let s): s
            }
        }
    }
    func list(_ l: List, who: Person?, next: String? = nil) async throws -> Rows {
        try await rows("browse", next.map { ["continuation": $0] } ?? ["browseId": "VL" + l.id], who: who)
    }
    /// Through the account where there is one, as on the site: a guest's searches are the first thing YouTube shuts.
    /// `sieve`: the filters, as one key.
    func search(_ q: String, sieve: String? = nil, who: Person?, next: String? = nil) async throws -> Rows {
        try await rows(
            "search",
            next.map { ["continuation": $0] }
                ?? ["query": q].merging(sieve.map { ["params": $0] } ?? [:]) { a, _ in a }, who: who)
    }
    /// `find`: the videos of this channel with these words, instead of a shelf of it.
    func channel(_ id: String, _ tab: Tab, find: String? = nil, who: Person? = nil, next: String? = nil) async throws
        -> Rows
    {
        try await rows(
            "browse",
            next.map { ["continuation": $0] } ?? find.map {
                ["browseId": id, "params": "EgZzZWFyY2jyBgQKAloA", "query": $0]
            } ?? ["browseId": id, "params": tab.key], who: who)
    }
    func part(_ p: Part, who: Person, next: String? = nil) async throws -> Rows {
        let body = next.map { ["continuation": $0] } ?? ["browseId": p.page]
        guard p == .playlists else {
            return try await rows("browse", body, who: who, steady: p != .home, days: p == .history)
        }
        // Its own two lists stand by themselves.
        var r = try read(try await ask("browse", body, who: who), further: next != nil)
        r.items.removeAll { ["WL", "LL"].contains($0.id) }
        return r
    }
    /// The Shorts one after another, as YouTube deals them out; empty for an account whose watch history is off.
    func shorts(who: Person?, next: String? = nil) async throws -> Rows {
        var r = Rows()
        guard let key = next else {
            // The first one at once; those after it are the next page.
            let j = try await ask(
                "reel/reel_item_watch",
                ["disablePlayerResponse": true, "inputType": "REEL_WATCH_INPUT_TYPE_SEEDLESS", "params": "CA8%3D"],
                who: who)
            guard j["status"].string == "REEL_ITEM_WATCH_STATUS_SUCCEEDED",
                let v = j["replacementEndpoint"]["reelWatchEndpoint"]["videoId"].string
            else { return r }
            r.items = [.video(Video(id: v, title: "", tall: true))]
            r.next = j["sequenceContinuation"].string
            return r
        }
        let j = try await ask("reel/reel_watch_sequence", ["continuation": key], who: who)
        var seen: Set<String> = []
        r.items = j["entries"].array.compactMap { $0.first("reelWatchEndpoint")["videoId"].string }.filter {
            seen.insert($0).inserted
        }.map { .video(Video(id: $0, title: "", tall: true)) }
        r.next =
            j["continuationEndpoint"].first("continuationCommand")["token"].string
            ?? j["continuationEndpoint"].first("token").string
        return r
    }
    /// What the account has anything in. Subscriptions are read from the site's own sidebar: their page, with none,
    /// shows a hundred channels YouTube would like one to follow.
    /// `was`: what is known already; what does not come this time stays as it was, and `whole` is false.
    func has(_ who: Person, was: Has = Has()) async throws -> (has: Has, whole: Bool) {
        async let home = tried { try await self.ask("browse", ["browseId": Part.home.page], who: who) }
        async let past = tried { try await self.ask("browse", ["browseId": Part.history.page], who: who) }
        async let decks = tried { try await self.part(.playlists, who: who) }
        async let guide = tried { try await self.ask("guide", [:], who: who) }
        async let reel = tried {
            try await self.ask(
                "reel/reel_item_watch",
                ["disablePlayerResponse": true, "inputType": "REEL_WATCH_INPUT_TYPE_SEEDLESS", "params": "CA8%3D"],
                who: who)
        }
        var h = was
        var seen: Set<String> = []
        var whole = true
        func filled(_ j: J) -> Bool? { (try? read(j, further: true))?.items.contains { $0.video != nil } }
        if let j = try await home, let f = filled(j) { h.home = f } else { whole = false }
        if let j = try await past, let f = filled(j) {
            h.records = Self.records(j)
            h.history = h.records || f
        } else {
            whole = false
        }
        if let j = try await reel {
            h.shorts = j["status"].string == "REEL_ITEM_WATCH_STATUS_SUCCEEDED"
        } else {
            whole = false
        }
        if let d = try await decks {
            h.decks = d.items.compactMap { if case .deck(let d) = $0 { d } else { nil } }
        } else {
            whole = false
        }
        guard let g = try await guide else { return (h, false) }
        h.follows = g.all("guideSubscriptionsSectionRenderer").flatMap { $0.all("guideEntryRenderer") }.compactMap {
            e in
            guard let id = e["navigationEndpoint"]["browseEndpoint"]["browseId"].string, id.hasPrefix("UC"),
                seen.insert(id).inserted
            else { return nil }
            return Has.Channel(
                id: id, name: e["formattedTitle"].text, art: Self.art(e["thumbnail"]),
                fresh: e["presentationStyle"].string == "GUIDE_ENTRY_PRESENTATION_STYLE_NEW_CONTENT"
                    || e["badges"]["liveBroadcasting"].v as? Bool == true)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (h, whole)
    }
    /// nil: it did not come. That the account is signed out is told.
    private func tried<T: Sendable>(_ f: @Sendable () async throws -> T) async throws -> T? {
        do { return try await f() } catch let e as Fault {
            if case .signedOut = e { throw e }
            return nil
        }
    }
    private static func records(_ j: J) -> Bool {
        !j.all("localWatchHistoryCommandType").contains { $0.string == "LOCAL_WATCH_HISTORY_COMMAND_TYPE_RESUME" }
    }

    /// YouTube translates titles into the language it is asked in. Nothing is translated into Zulu, so what is asked in
    /// it brings the titles as their
    /// authors wrote them; everything else is read from the English answer (measured 2026-12-25). `steady`: the same
    /// question brings the same list, so
    /// it is asked in all the languages at once; what is dealt out anew each time is asked for its titles afterwards,
    /// by their numbers.
    private func rows(_ end: String, _ body: [String: Any], who: Person?, steady: Bool = true, days: Bool = false)
        async throws -> Rows
    {
        let b = J(body)
        let wanted = Choice.titles ? Choice.languages : []
        let tongues = ["zu"] + wanted.filter { $0 != "en" }
        async let en = ask(end, b.v as? [String: Any] ?? [:], who: who)
        async let same = steady ? said(end, b, tongues, who: who) : [:]
        var r = try read(await en, further: body["continuation"] != nil, days: days)
        var names = await same
        if wanted.contains("en") {
            names["en"] = Dictionary(r.items.compactMap(\.video).map { ($0.id, $0.title) }) { a, _ in a }
        }
        // Search answers a little differently in another language: the videos missing there are asked about by their
        // numbers too.
        let left = r.items.compactMap(\.video?.id).filter { names["zu"]?[$0] == nil }
        if !left.isEmpty { for (l, n) in await titles(left, tongues) { names[l, default: [:]].merge(n) { a, _ in a } } }
        r.items = r.items.map {
            if case .video(var v) = $0, let t = Self.pick(v.id, names, wanted) {
                v.title = t
                return .video(v)
            } else {
                return $0
            }
        }
        return r
    }
    /// The first of the languages in which the title is another than its author's; none: the author's own.
    private static func pick(_ id: String, _ names: [String: [String: String]], _ wanted: [String]) -> String? {
        guard let own = names["zu"]?[id], !own.isEmpty else { return nil }
        return choose(own, wanted) { names[$0]?[id] } ?? own
    }
    /// The first wanted language there is a translation into. One the author wrote in stops the search as well: a video
    /// already in the first language is not
    /// shown in the second. YouTube does not tell that language, so it is read off the title by the system.
    private static func choose(_ own: String, _ wanted: [String], _ said: (String) -> String?) -> String? {
        lazy var spoken: String? = {
            let r = NLLanguageRecognizer()
            r.processString(own)
            return r.languageHypotheses(withMaximum: 1).first { $0.value > 0.6 }.map { Tongue.base($0.key.rawValue) }
        }()
        for l in wanted {
            if let t = said(l), !t.isEmpty, t != own { return t }
            if spoken == Tongue.base(l) { return nil }
        }
        return nil
    }
    private func said(_ end: String, _ b: J, _ tongues: [String], who: Person?) async -> [String: [String: String]] {
        await withTaskGroup(of: (String, [String: String]).self) { g in
            for l in tongues {
                g.addTask {
                    guard let j = try? await self.ask(end, b.v as? [String: Any] ?? [:], who: who, hl: l),
                        let r = try? await self.read(j, further: true)
                    else { return (l, [:]) }
                    return (l, Dictionary(r.items.compactMap(\.video).map { ($0.id, $0.title) }) { a, _ in a })
                }
            }
            var out: [String: [String: String]] = [:]
            for await (l, n) in g { out[l] = n }
            return out
        }
    }
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest _: URLRequest
        ) async -> URLRequest? { nil }
    }
    /// The titles of up to fifty videos at a time in several languages: YouTube makes a passing playlist of any numbers
    /// it is given, and a playlist is
    /// told whole beside a video (some 0.4 and 0.7 s, measured 2026-12-27). As a guest, for it is nobody's.
    private func titles(_ ids: [String], _ tongues: [String]) async -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        for from in stride(from: 0, to: ids.count, by: 50) {
            let some = Array(ids[from..<min(ids.count, from + 50)])
            guard let u = URL(string: "\(Self.origin)/watch_videos?video_ids=\(some.joined(separator: ","))") else {
                continue
            }
            var r = URLRequest(url: u)
            r.setValue(Self.siteAgent, forHTTPHeaderField: "User-Agent")
            guard let (_, a) = try? await net.data(for: r, delegate: Stay()),
                let to = (a as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
                let l = URLComponents(string: to)?.queryItems?.first(where: { $0.name == "list" })?.value
            else { continue }
            await withTaskGroup(of: (String, [String: String]).self) { g in
                for t in tongues {
                    g.addTask {
                        guard
                            let j = try? await self.ask("next", ["videoId": some[0], "playlistId": l], who: nil, hl: t)
                        else { return (t, [:]) }
                        return (
                            t,
                            Dictionary(
                                j.all("playlistPanelVideoRenderer").compactMap { v in
                                    v["videoId"].string.map { ($0, v["title"].text) }
                                }
                            ) { a, _ in a }
                        )
                    }
                }
                for await (t, n) in g { out[t, default: [:]].merge(n) { a, _ in a } }
            }
        }
        return out
    }
    /// What the open video is called by its author, and what it is called and what is told of it in the first wanted
    /// language it is translated into.
    func translated(_ id: String, or known: String) async -> (own: String, said: (title: String, text: String)?) {
        guard Choice.titles else { return (known, nil) }
        var all: [String: (String, String)] = [:]
        await withTaskGroup(of: (String, String, String).self) { g in
            for l in ["zu"] + Choice.languages {
                g.addTask {
                    guard let j = try? await self.ask("next", ["videoId": id], who: nil, hl: l) else {
                        return (l, "", "")
                    }
                    return (
                        l, j.first("videoPrimaryInfoRenderer")["title"].text,
                        j.first("videoSecondaryInfoRenderer")["attributedDescription"].text
                    )
                }
            }
            for await (l, t, d) in g { all[l] = (t, d) }
        }
        let own = all["zu"].flatMap { $0.0.isEmpty ? nil : $0.0 } ?? known
        guard let t = Self.choose(own, Choice.languages, { all[$0]?.0 }),
            let x = Choice.languages.lazy.compactMap({ all[$0] }).first(where: { $0.0 == t })
        else { return (own, nil) }
        return (own, (title: x.0, text: x.1))
    }

    /// The same videos under their titles as everywhere here.
    func named(_ v: [Video]) async -> [Video] {
        let wanted = Choice.titles ? Choice.languages : []
        var n = await titles(v.map(\.id), ["zu"] + wanted.filter { $0 != "en" })
        if wanted.contains("en") { n["en"] = Dictionary(v.map { ($0.id, $0.title) }) { a, _ in a } }
        return v.map {
            var x = $0
            if let t = Self.pick(x.id, n, wanted) { x.title = t }
            return x
        }
    }

    private func read(_ j: J, further: Bool, days: Bool = false) throws -> Rows {
        var items: [Item] = []
        var next: String?
        var seen: Set<String> = []
        var notes: [String: Note] = [:]
        func walk(_ x: J) {
            if let d = x.v as? [String: Any] {
                // Shelves among results are recommendations and Shorts pushed in between; advertisements have a slot of
                // their own.
                if ["shelfRenderer", "reelShelfRenderer", "gridShelfViewModel", "richShelfRenderer", "adSlotRenderer"]
                    .contains(where: { d[$0] != nil })
                {
                    return
                }
                if d["continuationItemRenderer"] != nil || d["continuationItemViewModel"] != nil {
                    next = x.all("token").compactMap(\.string).last ?? next
                    return
                }
                if let i = item(x) {
                    if seen.insert(i.id).inserted {
                        items.append(i)
                        notes[i.id] = Self.note(x)
                    }
                    return
                }
                if days, case let t = x["itemSectionRenderer"]["header"]["itemSectionHeaderRenderer"]["title"].text,
                    !t.isEmpty
                {
                    items.append(.day(t))
                }
                for (k, y) in d where !["header", "subMenu", "targetId"].contains(k) { walk(J(y)) }
            } else {
                x.array.forEach(walk)
            }
        }
        walk(j["contents"])
        walk(j["onResponseReceivedActions"])
        walk(j["onResponseReceivedCommands"])
        guard j["contents"].there || j["onResponseReceivedActions"].there || j["onResponseReceivedCommands"].there
        else {
            if let a = j["alerts"].first("text").v { throw Fault.refused(J(a).text) }
            // A list of exactly a hundred promises a next page, and that page comes with nothing in it.
            if further, let d = j.v as? [String: Any], Set(d.keys).isSubset(of: ["responseContext", "trackingParams"]) {
                return Rows()
            }
            throw Fault.odd()
        }
        var r = Rows(items: items, next: next, notes: notes)
        for c in j.all("chipViewModel") {
            if let t = c["text"].string, let k = c.first("continuationCommand")["token"].string { r.sorts[t] = k }
        }
        r.sieves = j.first("searchFilterOptionsDialogRenderer")["groups"].array.map { $0["searchFilterGroupRenderer"] }
            .map { g in
                // What this app does not show is no filter in it.
                Sieves(
                    name: g["title"].text,
                    all: g["filters"].array.map { $0["searchFilterRenderer"] }.filter {
                        !["Movies", "Purchased", "360°", "VR180", "3D", "Location"].contains($0["label"].text)
                    }.map {
                        Sieve(
                            name: $0["label"].text,
                            key: $0["navigationEndpoint"]["searchEndpoint"]["params"].string?.removingPercentEncoding,
                            on: $0["status"].string == "FILTER_STATUS_SELECTED")
                    })
            }
        let head = j["header"]["pageHeaderRenderer"]
        let meta = j["metadata"]["channelMetadataRenderer"]
        if let id = meta["externalId"].string {
            let words = head.all("metadataParts").flatMap(\.array).map { $0["text"].text }
            r.head = Channel(
                id: id, name: meta["title"].text, art: Self.art(meta["avatar"]),
                subs: words.first { $0.contains("subscriber") } ?? "", handle: words.first { $0.hasPrefix("@") } ?? "",
                banner: head.first("imageBannerViewModel").first("sources").array.last?["url"].string,
                text: meta["description"].text,
                more: head.first("showEngagementPanelEndpoint")["engagementPanel"].all("continuationCommand").first?[
                    "token"
                ].string)
            let there = Set(j.all("tabRenderer").compactMap { $0["title"].string })
            r.tabs = Set(Tab.allCases.filter { there.contains($0.title) })
            r.follow = Self.follow(j)
        }
        r.title = j["metadata"]["playlistMetadataRenderer"]["title"].string
        r.mine = head.first("playlistEditEndpoint").there || j["header"].first("deletePlaylistEndpoint").there
        return r
    }
    private static func note(_ x: J) -> Note? {
        var n = Note()
        for k in ["videoRenderer", "playlistVideoRenderer"] where x[k].there {
            n.set = x[k]["setVideoId"].string
            for m in x[k]["menu"].all("menuServiceItemRenderer") {
                let t = m.first("feedbackEndpoint")["feedbackToken"].string
                switch m["icon"]["iconType"].string {
                case "NOT_INTERESTED": n.hide = t
                case "REMOVE": n.mute = t
                default: break
                }
            }
            n.forget = x[k]["menu"]["menuRenderer"]["topLevelButtons"].first("feedbackEndpoint")["feedbackToken"].string
        }
        let l = x["lockupViewModel"]
        if l.there {
            n.set =
                l.all("playlistEditEndpoint").flatMap { $0["actions"].array }.first {
                    $0["action"].string == "ACTION_REMOVE_VIDEO"
                }?["setVideoId"].string
            for m in l["metadata"].all("listItemViewModel") {
                guard let t = m.first("feedbackEndpoint")["feedbackToken"].string else { continue }
                if m["title"].text.hasPrefix("Remove from watch history") {
                    n.forget = t
                    continue
                }
                switch m["leadingImage"]["sources"][0]["clientResource"]["imageName"].string {
                case "HIDE", "NOT_INTERESTED": n.hide = t
                case "REMOVE": n.mute = t
                default: break
                }
            }
        }
        return n == Note() ? nil : n
    }
    /// Both forms YouTube has its button in, on a video's page and on a channel's.
    private static func follow(_ j: J) -> Follow? {
        let old = j.first("subscribeButtonRenderer")
        let b = old.there ? old : j.first("subscribeButtonViewModel")
        // a guest, or one's own channel
        guard b.there, let on = b.first("subscribeEndpoint")["params"].string else { return nil }
        let bells = (b.all("menuServiceItemRenderer") + b.all("listItemViewModel")).compactMap { m -> Follow.Bell? in
            guard let k = m.first("modifyChannelNotificationPreferenceEndpoint")["params"].string else { return nil }
            return Follow.Bell(
                name: m["text"].there ? m["text"].text : m["title"].text, key: k, on: m["isSelected"].v as? Bool == true
            )
        }
        return Follow(
            on: (old.there ? old["subscribed"] : j.first("subscriptionStateEntity")["subscribed"]).v as? Bool == true,
            join: on, leave: b.first("unsubscribeEndpoint")["params"].string, bells: bells)
    }
    /// «2y ago», as the column beside a video has it, to «2 years ago», as everywhere else.
    private static func ago(_ s: String) -> String? {
        guard let m = s.wholeMatch(of: #/([0-9]+) ?(y|mo|w|d|h|m|min) ago/#), let n = Int(m.1) else { return nil }
        let u =
            ["y": "year", "mo": "month", "w": "week", "d": "day", "h": "hour", "m": "minute", "min": "minute"][
                String(m.2)] ?? ""
        return "\(n) \(u)\(n == 1 ? "" : "s") ago"
    }
    private func item(_ x: J) -> Item? {
        for k in ["videoRenderer", "playlistVideoRenderer", "gridVideoRenderer", "compactVideoRenderer"]
        where x[k].there {
            let r = x[k]
            guard let id = r["videoId"].string else { return nil }
            let who = r["ownerText"].there ? r["ownerText"] : r["shortBylineText"]
            let live =
                r.all("thumbnailOverlayTimeStatusRenderer").contains { $0["style"].string == "LIVE" }
                || r["badges"].all("style").contains { $0.string == "BADGE_STYLE_TYPE_LIVE_NOW" }
            let info =
                r["videoInfo"].there
                ? r["videoInfo"]["runs"].array.compactMap { $0["text"].string }.filter { $0 != " • " }
                : [
                    r["shortViewCountText"].there ? r["shortViewCountText"].text : r["viewCountText"].text,
                    r["publishedTimeText"].text,
                    r["upcomingEventData"]["startTime"].number.map { Self.when(Date(timeIntervalSince1970: $0)) } ?? "",
                ]
            return .video(
                Video(
                    id: id, title: r["title"].text, channel: who.text,
                    channelID: who["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
                    length: live ? "" : r["lengthText"].text, info: info.filter { !$0.isEmpty }.joined(separator: "  "),
                    live: live,
                    face: Self.art(r["channelThumbnailSupportedRenderers"].first("thumbnail")),
                    seen: Self.part(
                        r.all("thumbnailOverlayResumePlaybackRenderer").first?["percentDurationWatched"].number),
                    from: r["navigationEndpoint"]["watchEndpoint"]["startTimeSeconds"].number))
        }
        let c = x["channelRenderer"]
        if let id = c["channelId"].string {
            // YouTube puts the handle where the subscribers were and the subscribers where the number of videos was.
            let words = [c["subscriberCountText"].text, c["videoCountText"].text]
            return .channel(
                Channel(
                    id: id, name: c["title"].text, art: Self.art(c["thumbnail"]),
                    subs: words.first { $0.contains("subscriber") } ?? "",
                    handle: words.first { $0.hasPrefix("@") } ?? ""))
        }
        let short = x["shortsLockupViewModel"]
        if short.there {
            guard let id = short.first("reelWatchEndpoint")["videoId"].string else { return nil }
            return .video(
                Video(
                    id: id, title: short["overlayMetadata"]["primaryText"].text,
                    info: (short["overlayMetadata"]["secondaryText"].there
                        ? short["overlayMetadata"]["secondaryText"]
                        : short["overlayMetadata"].first("metadataParts")[0]["text"]).text, tall: true))
        }
        let post = x["backstagePostThreadRenderer"]["post"]["backstagePostRenderer"]
        if let id = post["postId"].string {
            let a = post["backstageAttachment"]
            let big = { (j: J) in
                j["thumbnails"].array.last?["url"].string.map { $0.hasPrefix("//") ? "https:" + $0 : $0 }
            }
            var video: Video?
            if a["videoRenderer"].there, case .video(let v)? = item(a) { video = v }
            return .post(
                Post(
                    id: id, author: post["authorText"].text,
                    channelID: post["authorEndpoint"]["browseEndpoint"]["browseId"].string,
                    art: Self.art(post["authorThumbnail"]), text: post["contentText"].text,
                    when: post["publishedTimeText"].text, likes: post["voteCount"].text,
                    pictures: a.all("backstageImageRenderer").compactMap { big($0["image"]) },
                    choices: a["pollRenderer"]["choices"].array.map { $0["text"].text }, video: video))
        }
        let l = x["lockupViewModel"]
        let meta = l["metadata"]["lockupMetadataViewModel"]
        guard let id = l["contentId"].string, let kind = l["contentType"].string else { return nil }
        // Beside a video the views come as a bare number with a sign before it: «10M».
        let lines = meta["metadata"]["contentMetadataViewModel"]["metadataRows"].array.map {
            $0["metadataParts"].array.map { p in
                p["accessibilityLabel"].string?.hasSuffix("views") == true && !p["text"].text.contains("view")
                    ? J(["content": p["text"].text + " views"])
                    : Self.ago(p["text"].text).map { J(["content": $0]) } ?? p["text"]
            }
        }
        let badge = l["contentImage"].all("thumbnailBadgeViewModel").compactMap { $0["text"].string }
        if ["PLAYLIST", "ALBUM", "PODCAST", "SHOW", "COURSE"].contains(where: { kind == "LOCKUP_CONTENT_TYPE_" + $0 }) {
            let words = lines.flatMap { $0.map(\.text) }.filter {
                ![
                    "Playlist", "Album", "Podcast", "View full playlist", "View full podcast", "Private", "Public",
                    "Unlisted",
                ].contains($0) && !$0.isEmpty
            }
            let first =
                l["itemPlayback"].first("watchEndpoint")["videoId"].string
                ?? l["rendererContext"].first("watchEndpoint")["videoId"].string
            return .deck(
                Deck(
                    id: id, name: meta["title"].text,
                    art: l["contentImage"].first("thumbnailViewModel")["image"]["sources"].array.last?["url"].string,
                    count: badge.first ?? "", info: words.prefix(2).joined(separator: "  "), first: first,
                    mine: l["metadata"].first("deletePlaylistEndpoint").there))
        }
        guard kind == "LOCKUP_CONTENT_TYPE_VIDEO" else { return nil }  // a mix is a list YouTube makes up itself
        // The channel's name is the line that leads to a channel; on the channel's own page there is none.
        var name = ""
        var home: String?
        var info: [String] = []
        for line in lines {
            if let c = line.first(where: { $0.first("browseId").string?.hasPrefix("UC") == true }), name.isEmpty {
                name = c.text
                home = c.first("browseId").string
            } else {
                info += line.map(\.text)
            }
        }
        let live = badge.contains { $0.uppercased() == "LIVE" }
        // In the home page's rows the name leads nowhere by itself: the face beside it does.
        let face = meta["image"]
        if name.isEmpty, face.there, let c = face.first("browseId").string, c.hasPrefix("UC") {
            home = c
            if let n = lines.first?.first?.text {
                name = n
                info.removeAll { $0 == n }
            }
        }
        return .video(
            Video(
                id: id, title: meta["title"].text, channel: name, channelID: home,
                length: badge.first { $0.contains(":") } ?? "",
                info: info.filter { !$0.isEmpty }.joined(separator: "  "), live: live,
                face: face.first("avatarViewModel")["image"]["sources"].array.last?["url"].string,
                seen: Self.part(
                    l["contentImage"].all("thumbnailOverlayProgressBarViewModel").first?["startPercent"].number),
                from: l["rendererContext"].first("watchEndpoint")["startTimeSeconds"].number))
    }
    /// «today at 13:00»: the words English as all here, the hours as the Mac has them.
    static func when(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        let s = f.string(from: d)
        return ["Today", "Tomorrow", "Yesterday"].contains(where: s.hasPrefix)
            ? s.prefix(1).lowercased() + s.dropFirst() : s
    }
    /// Per cent to a share; nothing where nothing was watched.
    private static func part(_ n: Double?) -> Double? { n.flatMap { $0 > 0 ? min(1, $0 / 100) : nil } }
    private static func art(_ j: J) -> String? {
        guard let u = j["thumbnails"].array.last?["url"].string else { return nil }
        return u.hasPrefix("//") ? "https:" + u : u
    }
    func about(_ key: String) async throws -> About {
        let a = try await ask("browse", ["continuation": key], who: nil).first("aboutChannelViewModel")
        guard a.there else { throw Fault.odd() }
        let links = a["links"].array.compactMap { l -> About.Link? in
            let x = l["channelExternalLinkViewModel"]
            let to = x["link"].first("urlEndpoint")["url"].string ?? ""
            // YouTube leads out through its own counter; the address itself lies inside.
            guard
                let u = URLComponents(string: to)?.queryItems?.first(where: { $0.name == "q" })?.value.flatMap(
                    URL.init(string:)) ?? URL(string: to), u.scheme?.hasPrefix("http") == true
            else { return nil }
            return About.Link(name: x["title"].text, shown: x["link"].text, url: u)
        }
        return About(
            links: links,
            facts: [a["videoCountText"].text, a["viewCountText"].text, a["joinedDateText"].text, a["country"].text]
                .filter { !$0.isEmpty })
    }
    /// A channel's address (@name, /c/, /user/) to its id.
    func channel(at url: String) async throws -> String {
        let j = try await ask("navigation/resolve_url", ["url": url], who: nil)["endpoint"]
        guard let id = j["browseEndpoint"]["browseId"].string, id.hasPrefix("UC") else {
            if let u = j["urlEndpoint"]["url"].string, u != url { return try await channel(at: u) }
            throw Fault.refused("There is no such channel.")
        }
        return id
    }

    // MARK: changes

    /// `on`: a like, false a dislike, nil neither.
    func like(_ id: String, _ on: Bool?, who: Person) async throws {
        _ = try await ask(
            "like/" + (on.map { $0 ? "like" : "dislike" } ?? "removelike"), ["target": ["videoId": id]], who: who,
            change: true)
    }
    private func edit(_ list: String, _ actions: [[String: Any]], who: Person, _ why: String) async throws -> J {
        let j = try await ask("browse/edit_playlist", ["playlistId": list, "actions": actions], who: who, change: true)
        guard j["status"].string == "STATUS_SUCCEEDED" else { throw Fault.refused(why) }
        return j
    }
    @discardableResult func later(_ id: String, _ on: Bool, who: Person) async throws -> String? {
        try await put(id, on, in: "WL", who: who, "YouTube did not change Watch Later.")
    }
    /// Into a playlist or out of it. What YouTube calls the row there comes back.
    @discardableResult func put(
        _ id: String, _ on: Bool, in list: String, who: Person, _ why: String = "YouTube did not change the playlist."
    ) async throws -> String? {
        try await edit(
            list,
            [
                on
                    ? ["action": "ACTION_ADD_VIDEO", "addedVideoId": id]
                    : ["action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID", "removedVideoId": id]
            ], who: who, why
        ).first("playlistEditVideoAddedResultData")["setVideoId"].string
    }
    /// `after` nil: to the very beginning.
    func move(_ row: String, after: String?, in list: String, who: Person) async throws {
        var a: [String: Any] = ["action": "ACTION_MOVE_VIDEO_AFTER", "setVideoId": row]
        if let after { a["movedSetVideoIdPredecessor"] = after }
        _ = try await edit(list, [a], who: who, "YouTube did not move the video.")
    }
    func rename(_ list: String, _ name: String, who: Person) async throws {
        _ = try await edit(
            list, [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": name]], who: who,
            "YouTube did not rename the playlist.")
    }
    func create(_ name: String, _ videos: [String], who: Person) async throws -> String {
        guard
            let id = try await ask(
                "playlist/create", ["title": name, "privacyStatus": "PRIVATE", "videoIds": videos], who: who,
                change: true)["playlistId"].string
        else { throw Fault.odd() }
        return id
    }
    func delete(_ list: String, who: Person) async throws {
        _ = try await ask("playlist/delete", ["playlistId": list], who: who, change: true)
    }
    /// In which of the account's own playlists the video already is.
    func holders(_ id: String, who: Person) async throws -> Set<String> {
        Set(
            try await ask("playlist/get_add_to_playlist", ["videoIds": [id], "excludeWatchLater": false], who: who).all(
                "playlistAddToOptionRenderer"
            ).filter { $0["containsSelectedVideos"].string == "ALL" }.compactMap { $0["playlistId"].string })
    }
    func follow(_ channel: String, _ on: Bool, key: String?, who: Person) async throws {
        var b: [String: Any] = ["channelIds": [channel]]
        if let key { b["params"] = key }
        _ = try await ask(on ? "subscription/subscribe" : "subscription/unsubscribe", b, who: who, change: true)
    }
    func ring(_ key: String, who: Person) async throws {
        _ = try await ask("notification/modify_channel_preference", ["params": key], who: who, change: true)
    }
    /// «Not interested», «Don't recommend channel», «Remove from watch history»: each is a key that came with the row.
    func tell(_ key: String, who: Person) async throws {
        _ = try await ask(
            "feedback", ["feedbackTokens": [key], "isFeedbackTokenUnencrypted": false, "shouldMerge": false], who: who,
            change: true)
    }
    /// The whole history: whether it is on, and the keys to turn it and to clear it.
    func past(_ who: Person) async throws -> (on: Bool, turn: String?, clear: String?) {
        let j = try await ask("browse", ["browseId": Part.history.page], who: who)
        let b = j.first("browseFeedActionsRenderer")["contents"].array.map { $0["buttonRenderer"] }
        func key(_ x: J?) -> String? {
            x?["navigationEndpoint"].first("confirmEndpoint").first("feedbackToken").string
                ?? x?.first("feedbackToken").string
        }
        return (
            Self.records(j), key(b.first { $0["targetId"].string == "history-watch-pause-resume-toggle" }),
            key(b.first { $0["icon"]["iconType"].string == "DELETE" })
        )
    }

    // MARK: what is watched, told to YouTube: only for an account whose history is on

    // from: where it was left, on whatever device
    struct Report: Sendable { var began: URL, went: URL, mark: String, from: Double? }
    /// The two addresses the site itself reports to, for this one watching of the video.
    func report(_ id: String, who: Person) async throws -> Report? {
        let j = try await ask("player", ["videoId": id, "contentCheckOk": true, "racyCheckOk": true], who: who)
        let t = j["playbackTracking"]
        guard let a = t["videostatsPlaybackUrl"]["baseUrl"].string.flatMap(URL.init(string:)),
            let b = t["videostatsWatchtimeUrl"]["baseUrl"].string.flatMap(URL.init(string:))
        else { return nil }
        return Report(
            began: a, went: b,
            mark: String(
                (0..<16).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".randomElement()!
                }), from: j["playerConfig"]["playbackStartConfig"]["startSeconds"].number)
    }
    /// `from` nil: it has begun at `to`; otherwise the stretch that has been watched.
    func tell(_ r: Report, from: Double?, to: Double, who: Person) async {
        guard let c = Session.read(who) else { return }
        func n(_ x: Double) -> String { String(format: "%.3f", x) }
        var q = ["ver": "2", "cpn": r.mark, "cmt": n(to), "el": "detailpage"]
        if let from {
            q["st"] = n(from)
            q["et"] = n(to)
        }
        guard var u = URLComponents(url: from == nil ? r.began : r.went, resolvingAgainstBaseURL: false) else { return }
        u.queryItems =
            (u.queryItems ?? []).filter { q[$0.name] == nil } + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let to = u.url else { return }
        var a = URLRequest(url: to)
        a.setValue(Self.siteAgent, forHTTPHeaderField: "User-Agent")
        a.setValue(c.map { "\($0)=\($1)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        for (k, v) in who.page { a.setValue(v, forHTTPHeaderField: k) }
        _ = try? await net.data(for: a)
    }
}
