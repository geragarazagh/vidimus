import CryptoKit
import Foundation
// What both apps ask of YouTube's servers in the same way: the request, its signature, the answer, what can go wrong.
// What each app asks for, and how it reads the answer, is in its own api.swift.

func clock(_ s: Int) -> String {
    let h = s / 3600
    let m = s / 60 % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
}

/// Why something did not come. `AppFolder.site` is the name of the service in the words for people.
enum Fault: LocalizedError {
    case offline, slow
    /// YouTube does not give this one thing, and says why.
    case refused(String)
    /// The answer has another form than expected; the place in our code tells where to look.
    case changed(String)
    case signedOut(Person?)
    /// YouTube's own trouble: an answer of 500 and above, or 429.
    case unwell(Int)
    /// Too many questions from this connection: a guest gets nothing for a while.
    case shut

    static func odd(_ file: String = #fileID, _ line: Int = #line) -> Fault { .changed("\(file):\(line)") }

    /// For a report and the terminal; it names nobody.
    var mark: String {
        switch self {
        case .offline: "offline"
        case .slow: "slow"
        case .refused(let why): "refused: \(why)"
        case .changed(let place): "changed at \(place)"
        case .signedOut: "signed out"
        case .unwell(let code): "answered \(code)"
        case .shut: "guests refused (403)"
        }
    }
    private static let aged = "this version cannot read it"
    /// Told by these words, a newer version is the only cure: the button for it stands beside them.
    static func isAged(_ told: String) -> Bool { told.contains(aged) }
    var errorDescription: String? {
        switch self {
        case .offline: return "No connection."
        case .slow: return "\(AppFolder.site) did not answer in time."
        case .refused(let why): return why
        case .changed(let place):
            return "\(AppFolder.site) has changed, and \(Self.aged) (\(place))."
        case .signedOut(let p):
            if p == nil, Person.all.isEmpty { return "Nobody is signed in." }
            let name = p?.name ?? ""
            return Person.all.count > 1 && !name.isEmpty
                ? "Google has signed \(name) out." : "Google has signed you out."
        case .unwell(let code): return "\(AppFolder.site) answered \(code)."
        case .shut: return "YouTube is refusing requests from this connection for now."
        }
    }
}

/// A walk through YouTube's JSON: `j["a"]["b"][0].string`; what is missing is simply nil further down.
struct J: @unchecked Sendable {  // @unchecked: parsed JSON, never changed
    let v: Any?
    init(_ v: Any?) { self.v = v }
    init(data: Data) throws {
        guard let o = try? JSONSerialization.jsonObject(with: data) else { throw Fault.odd() }
        v = o
    }
    subscript(k: String) -> J { J((v as? [String: Any])?[k]) }
    subscript(i: Int) -> J {
        let a = v as? [Any]
        return J(a.flatMap { $0.indices.contains(i) ? $0[i] : nil })
    }
    var there: Bool { v != nil }
    var string: String? { v as? String }
    var number: Double? { (v as? NSNumber)?.doubleValue ?? string.flatMap(Double.init) }
    var array: [J] { (v as? [Any] ?? []).map(J.init) }
    var runs: [J] { self["runs"].array }
    /// The words, in whichever of YouTube's four forms they come.
    var text: String {
        string ?? self["simpleText"].string ?? self["content"].string
            ?? runs.compactMap { $0["text"].string }.joined()
    }
    /// Every value under the key, at any depth. A list is walked in its order. The keys of an object have none once
    /// parsed, so they are taken by the alphabet: the answer is at least the same every time.
    func all(_ key: String) -> [J] {
        var out: [J] = []
        func walk(_ x: Any) {
            if let d = x as? [String: Any] {
                if let h = d[key] { out.append(J(h)) }
                for k in d.keys.sorted() where k != key { walk(d[k]!) }
            } else if let a = x as? [Any] {
                a.forEach(walk)
            }
        }
        if let v { walk(v) }
        return out
    }
    func first(_ key: String) -> J { all(key).first ?? J(nil) }
}

/// YouTube answers a change with a token; sent back with the next request it makes sure the change is seen there.
/// Without it a list read right after a change came as it had been, for many seconds (measured 2026-12-25).
struct Receipt: Sendable { var token: String, until: Date }

/// The part of `actor YouTube` that is one in both apps. An app gives what stands below and gets the rest.
protocol Wire: Actor {
    static var origin: String { get }  // the site the requests are made for
    static var out: Set<Int> { get }  // the answers by which Google says that the account is signed out
    var net: URLSession { get }
    var receipts: [Person: Receipt] { get set }
    var solvers: [String: Task<Solver, Error>] { get set }  // by the build of the player whose puzzles they answer
    /// A question in the app's own way: as which client it asks.
    func ask(_ end: String, _ body: [String: Any], _ who: Person) async throws -> J
}

extension Wire {
    static var siteAgent: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + "Version/27.3 Safari/605.1.15"
    }
    /// YouTube's own app for televisions, as yt-dlp names it.
    static var cobalt: String { "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version" }
    static var telly: [String: Any] {
        ["clientName": "TVHTML5", "clientVersion": "5.20260707", "userAgent": cobalt, "hl": "en"]
    }
    static var www: String { "https://www.youtube.com" }
    /// Today, as it stands in the number of a web client's version.
    static var day: String {
        Date.now.formatted(
            .verbatim(
                "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)", timeZone: .gmt,
                calendar: .init(identifier: .gregorian)))
    }

    // MARK: asking

    /// The answer's body. `change`: something is being changed at YouTube; such a request goes again only when it
    /// surely never left, or the comment, the song, would stand there twice.
    func send(_ r: URLRequest, who: Person? = nil, change: Bool = false) async throws -> Data {
        // The line drops for a moment now and then: one more try before saying so.
        for last in [false, true] {
            do {
                let (d, answer) = try await net.data(for: r)
                let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 || code == 206 { return d }
                if let who, Self.out.contains(code) { throw Fault.signedOut(who) }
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
                let unsent: Set<URLError.Code> = [
                    .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                ]
                if last || (change && !unsent.contains(e.code)) {
                    throw e.code == .timedOut ? Fault.slow : Fault.offline
                }
                try await Task.sleep(for: .milliseconds(400))
            } catch let e as NSError where e.domain == NSPOSIXErrorDomain {
                throw Fault.offline  // a line cut under the request comes so now and then
            }
        }
        throw Fault.offline
    }

    func request(
        _ end: String, _ body: [String: Any], client: [String: Any], headers: [String: String] = [:],
        more: [String: Any] = [:], at origin: String = Self.origin
    ) throws -> URLRequest {
        var r = URLRequest(url: URL(string: "\(origin)/youtubei/v1/\(end)?prettyPrint=false")!)
        r.httpMethod = "POST"
        let usual = [
            "User-Agent": Self.siteAgent, "Content-Type": "application/json", "Origin": origin, "X-Origin": origin,
        ]
        for (k, v) in usual.merging(headers, uniquingKeysWith: { $1 }) { r.setValue(v, forHTTPHeaderField: k) }
        var b = body
        b["context"] = ["client": client, "user": [:], "request": more] as [String: Any]
        r.httpBody = try JSONSerialization.data(withJSONObject: b)
        return r
    }

    /// One question to YouTube's own interface: as a guest, or in an account's name.
    func post(
        _ end: String, _ body: [String: Any], client: [String: Any], headers: [String: String] = [:],
        who: Person? = nil, change: Bool = false, at origin: String = Self.origin
    ) async throws -> J {
        guard let who else {
            return try J(data: await send(request(end, body, client: client, headers: headers, at: origin)))
        }
        var more: [String: Any] = [:]
        if let paper = receipts[who], paper.until > .now {
            more["consistencyTokenJars"] = [["encryptedTokenJarContents": paper.token, "expirationSeconds": "600"]]
        }
        let signed = try Self.signed(who, origin).merging(headers) { $1 }
        let r = try request(end, body, client: client, headers: signed, more: more, at: origin)
        let j = try J(data: await send(r, who: who, change: change))
        // A dead session is answered as a stranger is, with no error; only this mark, there in every answer, tells.
        let marks = j["responseContext"]["serviceTrackingParams"].array.flatMap { $0["params"].array }
        if marks.contains(where: { $0["key"].string == "logged_in" && $0["value"].string == "0" }) {
            throw Fault.signedOut(who)
        }
        let paper = j["responseContext"]["consistencyTokenJar"]
        if let t = paper["encryptedTokenJarContents"].string {
            receipts[who] = Receipt(token: t, until: .now + (paper["expirationSeconds"].number ?? 600))
        }
        return j
    }

    /// What makes a request one of this account's.
    static func signed(_ who: Person, _ origin: String = Self.origin) throws -> [String: String] {
        guard let c = Session.read(who), let sid = c["__Secure-3PAPISID"] else { throw Fault.signedOut(who) }
        let now = Int(Date.now.timeIntervalSince1970)
        // nosemgrep (the form of YouTube's own request, nothing is protected by it)
        let hash = Insecure.SHA1.hash(data: Data("\(now) \(sid) \(origin)".utf8))
        return [
            "Cookie": c.map { "\($0)=\($1)" }.joined(separator: "; "), "X-Goog-AuthUser": "0", "Origin": origin,
            "X-Origin": origin,
            "Authorization": "SAPISIDHASH \(now)_\(hash.map { String(format: "%02x", $0) }.joined())",
        ].merging(who.page) { $1 }
    }

    // MARK: who is signed in

    /// As Google shows the account to others.
    func account(_ who: Person) async throws -> Person.Card {
        let h = try await ask("account/account_menu", [:], who).first("activeAccountHeaderRenderer")
        guard h.there else { throw Fault.signedOut(who) }
        return Self.card(h, id: who.id)
    }
    /// The channels of a Google account: its own and those it runs, each with the number that goes with every request
    /// (its own has none).
    func channels(_ who: Person) async throws -> [Person.Card] {
        let body = [
            "requestType": "ACCOUNTS_LIST_REQUEST_TYPE_CHANNEL_SWITCHER", "callCircumstance": "SWITCHING_USERS_FULL",
        ]
        return try await ask("account/accounts_list", body, who).all("accountItemRenderer")
            .filter { $0["isDisabled"].v as? Bool != true }.map { Self.card($0) }
    }
    static func card(_ i: J, id: String = "") -> Person.Card {
        let handle = i["channelHandle"].text
        let name = i["accountName"].text
        return Person.Card(
            id: id, name: name, handle: handle.isEmpty ? name : handle,
            face: i["accountPhoto"]["thumbnails"].array.last?["url"].string
                .map { ($0.hasPrefix("//") ? "https:" + $0 : $0).replacing(#/=s[0-9]+/#, with: "=s176") },
            page: i.all("pageIdToken").first?["pageId"].string)
    }

    // MARK: the whole files

    /// The one who answers the puzzles of this build of YouTube's player. A new player comes out every few days; an old
    /// one still solves for a while. `fresh`: the one at hand has just failed.
    func solver(_ build: String, fresh: Bool = false) async throws -> Solver {
        while let t = solvers[build] {
            if let s = try? await t.value, s.made > .now - (fresh ? 600 : 21600) { return s }
            if solvers[build] == t { break }  // else another one asked meanwhile: its solver is waited for
        }
        let t = Task {
            try await Solver.make(build) { u in
                var r = URLRequest(url: u)
                r.setValue(Self.siteAgent, forHTTPHeaderField: "User-Agent")
                return try await self.send(r)
            }
        }
        solvers[build] = t
        do { return try await t.value } catch {
            if solvers[build] == t { solvers[build] = nil }
            throw error
        }
    }
    /// What a player says of itself when it asks for whole files.
    static func asking(_ id: String, _ s: Solver) -> [String: Any] {
        [
            "videoId": id, "contentCheckOk": true, "racyCheckOk": true,
            "playbackContext": [
                "contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": s.stamp]
            ],
        ]
    }
    /// The address of one file, both puzzles answered. nil: YouTube gives none for this one.
    func open(_ file: J, _ s: Solver) async throws -> URL? {
        var address = file["url"].string
        var extra: [URLQueryItem] = []
        if address == nil, let c = file["signatureCipher"].string {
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
}
