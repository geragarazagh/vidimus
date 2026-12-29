import Security
import Synchronization
import WebKit
// The accounts both apps are signed in to, and Google's own sign-in.

/// An account the app is signed in to, one of any number. The id names its files and stands in screens and tabs; what
/// it is called lies in
/// accounts.json, in the order they were added, which is the order of the sidebar.
struct Person: Codable, Hashable, Identifiable, Sendable {
    let id: String
    init(_ id: String) { self.id = id }
    init(from d: any Decoder) throws { id = try d.singleValueContainer().decode(String.self) }
    func encode(to e: any Encoder) throws {
        var c = e.singleValueContainer()
        try c.encode(id)
    }

    /// `name`: as Google had it at the sign-in; `handle`: how others see the account.
    /// `page`: the number of a channel the Google account runs besides its own.
    struct Card: Codable, Hashable, Sendable {
        var id: String, name: String, handle: String, face: String?, page: String? = nil
    }
    private static let file = Session.folder.appending(path: "accounts.json")
    private static let kept = Mutex<[Card]>(
        (try? JSONDecoder().decode([Card].self, from: Data(contentsOf: file))) ?? [])
    static var cards: [Card] { kept.withLock { $0 } }
    static var all: [Person] { cards.map { Person($0.id) } }
    var card: Card? { Self.cards.first { $0.id == id } }
    var name: String { card?.name ?? "" }
    /// What makes a request this channel's, where the account has several.
    var page: [String: String] { card?.page.map { ["X-Goog-PageId": $0] } ?? [:] }
    static func put(_ c: Card) {
        change { l in if let i = l.firstIndex(where: { $0.id == c.id }) { l[i] = c } else { l.append(c) } }
    }
    static func remove(_ p: Person) { change { l in l.removeAll { $0.id == p.id } } }
    private static func change(_ f: (inout [Card]) -> Void) {
        kept.withLock { l in
            f(&l)
            try? FileManager.default.createDirectory(at: Session.folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(l).write(to: file, options: .atomic)
        }
    }
    /// By what a terminal gives: the id, the name or the handle, in any case.
    static func find(_ s: String) -> Person? {
        let s = s.lowercased()
        return cards.first {
            [$0.id, $0.name, $0.handle, String($0.handle.dropFirst())].contains { $0.lowercased() == s }
        }.map { Person($0.id) }
    }
}

/// The app's own sign-ins, one an account, apart from the browser and from the other app: signing out there does not
/// touch them. The cookies are made in
/// the window below, and no page is opened with them afterwards (Google renews the cookies of an open page, and a set
/// kept elsewhere goes stale and may be
/// shut out with the whole session); the one that must be, Vidimus's player (site.swift), writes back what is renewed.
/// They lie in the Keychain, readable by this app alone. Every request asks for them, so what was read is remembered
/// while the app is open.
enum Session {
    static let folder = AppFolder.url  // the app says where
    private static let kept = Mutex<[Person: [String: String]]>([:])
    static func read(_ p: Person) -> [String: String]? {
        if let c = kept.withLock({ $0[p] }) { return c }
        guard let d = Safe.read(p.id), let c = try? JSONDecoder().decode([String: String].self, from: d),
            c["__Secure-3PAPISID"] != nil
        else { return nil }
        kept.withLock { $0[p] = c }
        return c
    }
    static func remove(_ p: Person) {
        kept.withLock { $0[p] = nil }
        Safe.remove(p.id)
    }
    /// Cookies Google has renewed: the channels of one account share them, and by an old set the others would be signed
    /// out.
    static func renew(_ c: [String: String], _ p: Person) {
        let old = read(p)?["__Secure-3PAPISID"]  // by the one before: Google may renew this one too
        for q in Person.all where q == p || (old != nil && read(q)?["__Secure-3PAPISID"] == old) { try? write(c, q) }
    }
    static func write(_ c: [String: String], _ p: Person) throws {
        try Safe.write(JSONEncoder().encode(c), p.id)
        kept.withLock { $0[p] = c }
    }
}

/// The Keychain, an item an account. With a folder of its own (a check) the app keeps them there as files, and the real
/// ones are not touched.
private enum Safe {
    private static func item(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: AppFolder.id, kSecAttrAccount: id]
    }
    private static func file(_ id: String) -> URL? { AppFolder.test?.appending(path: "session-\(id).json") }
    static func read(_ id: String) -> Data? {
        if let f = file(id) { return try? Data(contentsOf: f) }
        var q = item(id)
        var out: CFTypeRef?
        q[kSecReturnData] = true
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func remove(_ id: String) {
        if let f = file(id) {
            try? FileManager.default.removeItem(at: f)
        } else {
            SecItemDelete(item(id) as CFDictionary)
        }
    }
    static func write(_ d: Data, _ id: String) throws {
        if let f = file(id) {
            try d.write(to: f, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
            return
        }
        var r = SecItemUpdate(item(id) as CFDictionary, [kSecValueData: d] as CFDictionary)
        // nosemgrep (a question at every request to YouTube would make the app of no use; other apps cannot read it)
        if r == errSecItemNotFound {
            var q = item(id)
            q[kSecValueData] = d
            q[kSecAttrLabel] = AppFolder.name
            r = SecItemAdd(q as CFDictionary, nil)
        }
        guard r == errSecSuccess else {
            throw NSError(
                domain: NSOSStatusErrorDomain, code: Int(r),
                userInfo: [
                    NSLocalizedDescriptionKey: SecCopyErrorMessageString(r, nil) as String?
                        ?? "The Keychain did not take the sign-in."
                ])
        }
    }
}

/// Google's own sign-in page in a window of the app. The web store lives in memory only and goes with the window.
@MainActor final class SignIn: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static var open: SignIn?
    static let start = URL(
        string: "https://accounts.google.com/ServiceLogin?service=youtube&hl=en&continue="
            + "https://www.youtube.com/signin?action_handle_signin=true&app=desktop&next=%2F".addingPercentEncoding(
                withAllowedCharacters: .alphanumerics)!)!
    private let web: WKWebView, window: NSWindow, who: Person?, done: ([Person]) -> Void
    private var place: NSKeyValueObservation?

    /// `done` is given all that are signed in by it, the one meant first.
    /// `who`: an account Google has signed out; nil: another one. Whichever account is then really signed in to, that
    /// one it is.
    static func show(_ who: Person?, _ done: @escaping ([Person]) -> Void) {
        if let o = open {
            if o.who == who {
                o.window.makeKeyAndOrderFront(nil)
                return
            }
            o.window.close()
        }
        open = SignIn(who, done)
    }
    private init(_ who: Person?, _ done: @escaping ([Person]) -> Void) {
        self.who = who
        self.done = done
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: c)
        web.customUserAgent = YouTube.siteAgent
        window = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = who.map { "Sign In: \($0.name)" } ?? "Sign In"
        window.contentView = web
        window.isReleasedWhenClosed = false
        window.delegate = self
        web.navigationDelegate = self
        // Whose page takes the password is to be seen.
        place = web.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in
            MainActor.assumeIsolated { self?.window.subtitle = w.url?.host() ?? "" }
        }
        web.load(URLRequest(url: Self.start))
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_: Notification) {
        web.stopLoading()
        if Self.open === self { Self.open = nil }
    }
    /// Google hands over to youtube.com/signin, and that to the site's first page. By then the cookies are made, and
    /// the page itself is
    /// not let in: its script would begin to renew them.
    func webView(_: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard r.isForMainFrame, let u = r.response.url, u.host() == "www.youtube.com", u.path() != "/signin" else {
            return .allow
        }
        await finish()
        return .cancel
    }
    private func finish() async {
        let got = await web.configuration.websiteDataStore.httpCookieStore.allCookies().filter {
            $0.domain.hasSuffix("youtube.com")
        }
        let jar = Dictionary(got.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        let new = Person(String(UUID().uuidString.prefix(8)).lowercased())
        defer { Session.remove(new) }
        do {
            guard Set(jar.keys).isSuperset(of: ["__Secure-3PAPISID", "LOGIN_INFO"]) else {
                throw Fault.refused("Google did not finish the sign-in.")
            }
            try Session.write(jar, new)
            // Which of its channels, if it has several; then each is an account of its own here. One that is here
            // already is known by its handle and is only
            // signed in anew, all of this Google account with it.
            var all = (try? await YouTube.shared.channels(new)) ?? []
            if all.count < 2 { all = [try await YouTube.shared.account(new)] }
            func old(_ c: Person.Card) -> Person.Card? {
                Person.cards.first {
                    $0.handle == c.handle && $0.page == c.page && ($0.handle.hasPrefix("@") || $0.id == who?.id)
                }
            }  // without a channel the handle is only a name, and two may have one
            let fresh = all.filter { old($0) == nil }
            let asked = all.count > 1 && !fresh.isEmpty && who == nil ? Self.choose(fresh) : who == nil ? fresh : []
            guard let asked else {
                window.close()
                return
            }
            var on: [Person] = []
            for c in all {
                if let o = old(c) {
                    let p = Person(o.id)
                    try Session.write(jar, p)
                    on.append(p)
                }
            }
            func add(_ x: Person.Card) throws {
                var c = x
                c.id = String(UUID().uuidString.prefix(8)).lowercased()
                let p = Person(c.id)
                try Session.write(jar, p)
                Person.put(c)
                on.append(p)
            }
            let had = on.count
            for x in asked { try add(x) }
            // Signed in to another account than the one asked for, and it is not here yet: it is added.
            if on.isEmpty, let c = all.first { try add(c) }
            // The one asked for goes first, else the first of the new ones, else the first of all.
            if let i = on.firstIndex(where: { $0 == who }) ?? (on.count > had ? had : nil) {
                on.insert(on.remove(at: i), at: 0)
            }
            window.close()
            done(on)
        } catch {
            NSAlert(error: error).runModal()
            web.load(URLRequest(url: Self.start))
        }
    }
    /// nil: none of them.
    static func choose(_ all: [Person.Card]) -> [Person.Card]? {
        let a = NSAlert()
        a.messageText = all.count == 1 ? "Add this channel?" : "Which channels are to be added?"
        a.addButton(withTitle: "Add")
        a.addButton(withTitle: "Cancel")
        let boxes = all.enumerated().map { n, c in
            let b = NSButton(
                checkboxWithTitle: c.handle == c.name ? c.name : "\(c.name)  \(c.handle)", target: nil, action: nil)
            b.state = n == 0 ? .on : .off
            return b
        }
        let l = NSStackView(views: boxes)
        l.orientation = .vertical
        l.alignment = .leading
        l.spacing = 8
        l.setFrameSize(l.fittingSize)
        // More than some twelve scroll.
        if l.frame.height > 300 {
            let s = NSScrollView(frame: NSRect(x: 0, y: 0, width: l.frame.width + 20, height: 300))
            s.drawsBackground = false
            s.hasVerticalScroller = true
            s.documentView = l
            l.scroll(NSPoint(x: 0, y: l.frame.height))
            a.accessoryView = s
        } else {
            a.accessoryView = l
        }
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let on = zip(all, boxes).filter { $1.state == .on }.map(\.0)
        return on.isEmpty ? nil : on
    }
    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError e: Error) {
        let e = e as NSError
        // our own refusal of the page comes here too, from WebKit's domain
        guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled else { return }
        let a = NSAlert()
        a.messageText = "No connection."
        a.addButton(withTitle: "Try Again")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { web.load(URLRequest(url: Self.start)) } else { window.close() }
    }
}
