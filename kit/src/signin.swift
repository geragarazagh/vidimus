import WebKit

/// Google's own sign-in page in a window of the app. The web store lives in memory only and goes with the window.
@MainActor final class SignIn: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static var open: SignIn?
    static let start = URL(
        // Google's own page speaks the first language of the Mac.
        string:
            "https://accounts.google.com/ServiceLogin?service=youtube&hl=\(Locale.preferredLanguages.first ?? "en")&continue="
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
    /// the page itself is not let in: its script would begin to renew them.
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
            // already is known by its handle and is only signed in anew, all of this Google account with it.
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
