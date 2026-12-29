import WebKit

/// The cookies of a person for the page below. Google renews the cookies of a session whose page is open and lets the
/// old ones go stale, so what
/// it renews is written back at once into the one file the requests read too.
@MainActor final class Jar: NSObject, WKHTTPCookieStoreObserver {
    private static var all: [Person: Jar] = [:], filling: [Person: Task<Jar?, Never>] = [:]
    let store = WKWebsiteDataStore.nonPersistent()
    private let who: Person
    private var saving: Task<Void, Never>?
    private init(_ p: Person) { who = p }
    static func of(_ p: Person) async -> Jar? {
        if let j = all[p] { return j }
        // Two tabs at once: the second waits until the cookies are in.
        if let f = filling[p] { return await f.value }
        let t = Task { await fill(p) }
        filling[p] = t
        defer { filling[p] = nil }
        return await t.value
    }
    private static func fill(_ p: Person) async -> Jar? {
        guard let c = Session.read(p) else { return nil }
        let j = Jar(p)
        for (k, v) in c {
            if let x = HTTPCookie(properties: [
                .name: k, .value: v, .domain: ".youtube.com", .path: "/", .secure: "TRUE",
                .expires: Date.now + 86400 * 300,
            ]) {
                await j.store.httpCookieStore.setCookie(x)
            }
        }
        all[p] = j
        j.store.httpCookieStore.add(j)
        return j
    }
    /// Signed in anew: the old set must not be written over the new one.
    static func forget(_ p: Person) {
        if let j = all.removeValue(forKey: p) {
            j.saving?.cancel()
            j.store.httpCookieStore.remove(j)
        }
    }
    nonisolated func cookiesDidChange(in _: WKHTTPCookieStore) {
        Task { @MainActor in
            saving?.cancel()
            // They come by the dozen; a third of a second gathers them into one write.
            saving = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { await save() }
            }
        }
    }
    private func save() async {
        // ST-… are notes of the page to itself, new ones with every click.
        let now = await store.httpCookieStore.allCookies().filter {
            $0.domain.hasSuffix("youtube.com") && !$0.name.hasPrefix("ST-")
        }
        let c = Dictionary(now.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        guard Self.all[who] === self, !Task.isCancelled, c["__Secure-3PAPISID"] != nil, c["LOGIN_INFO"] != nil,
            c["SID"] != nil, c != Session.read(who)
        else { return }
        Session.renew(c, who)
    }
}

/// The second way to the picture: YouTube's own page under a sign-in, as Safari has it, with everything but the picture
/// hidden and our own controls
/// over it. Taken only when a guest is not given the video (its address shut out; an age limit), since it is slower to
/// begin.
@MainActor final class Site: NSObject, WKNavigationDelegate, WKUIDelegate {
    struct State {
        var at = 0.0, from = 0.0, to = 0.0, loaded = 0.0, height = 0, paused = true, starved = false, ended = false,
            advert = false, track: String?, levels: [Int] = []
    }
    let web: WKWebView
    var told: ((State) -> Void)?, failed: ((Error) -> Void)?, key: (() -> Void)?
    private var jumps = 0, came = false, patience: Task<Void, Never>?

    /// What WebKit keeps hold of; the page itself is held by the player alone.
    private final class Ear: NSObject, WKScriptMessageHandler {
        weak var site: Site?
        func userContentController(_: WKUserContentController, didReceive m: WKScriptMessage) {
            if let o = m.body as? [String: Any] { site?.hear(o) }
        }
    }

    init(
        _ id: String, jar: Jar, at: Double, play: Bool, rate: Float, volume: Float, track: String?, live: Bool,
        most: Int
    ) {
        let c = WKWebViewConfiguration()
        let ear = Ear()
        c.websiteDataStore = jar.store
        c.mediaTypesRequiringUserActionForPlayback = []
        c.allowsAirPlayForMediaPlayback = false
        let set: [String: Any] = [
            "id": id, "at": at, "want": play, "rate": rate, "volume": volume, "track": track ?? "", "live": live,
            "most": most,
        ]
        let json =
            (try? JSONSerialization.data(withJSONObject: set)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        c.userContentController.add(ear, name: "vidimus")
        c.userContentController.addUserScript(
            WKUserScript(
                source: "const VIDIMUS = \(json);\n" + Self.script, injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720), configuration: c)
        super.init()
        ear.site = self
        web.customUserAgent = YouTube.siteAgent
        web.navigationDelegate = self
        web.uiDelegate = self
        web.underPageBackgroundColor = .black
        var u = URLComponents()
        u.scheme = "https"
        u.host = "www.youtube.com"
        u.path = "/watch"
        u.queryItems =
            [URLQueryItem(name: "v", value: id)] + (at > 1 ? [URLQueryItem(name: "t", value: "\(Int(at))s")] : [])
        if let u = u.url { web.load(URLRequest(url: u)) }
        patience = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            if !Task.isCancelled, let self, !came { failed?(Fault.slow) }
        }
    }
    func close() {
        patience?.cancel()
        told = nil
        failed = nil
        key = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.configuration.userContentController.removeAllUserScripts()
        web.stopLoading()
        web.removeFromSuperview()
        Task { [web] in
            await web.pauseAllMediaPlayback()
            web.loadHTMLString("", baseURL: nil)
        }
    }
    private func hear(_ o: [String: Any]) {
        if o["key"] != nil {
            key?()
            return
        }
        if let why = o["refused"] as? String {
            failed?(Fault.refused(why.isEmpty ? "YouTube does not play this video." : why))
            return
        }
        // An advertisement, for an account without Premium: until Play is pressed only that the page is there.
        if let on = o["ad"] as? Bool {
            came = true
            if on { told?(State(paused: o["paused"] as? Bool ?? false, advert: true)) }
            return
        }
        // Said before the last jump was heard there: it would throw the timeline back.
        guard (o["jumps"] as? Int ?? 0) == jumps else { return }
        func n(_ k: String) -> Double {
            let d = (o[k] as? NSNumber)?.doubleValue ?? 0
            return d.isFinite ? d : 0
        }
        func b(_ k: String) -> Bool { o[k] as? Bool ?? false }
        let s = State(
            at: n("at"), from: n("from"), to: n("to"), loaded: n("loaded"), height: Int(n("height")),
            paused: b("paused"), starved: b("starved"), ended: b("ended"), track: o["track"] as? String,
            levels: o["levels"] as? [Int] ?? [])
        came = true
        told?(s)
    }
    private func run(_ s: String) {
        web.evaluateJavaScript("window.vidimus && (() => { const M = window.vidimus; \(s) })(); 0")
    }
    func play() { run("M.want = true; M.go()") }
    func pause() { run("M.want = false; M.go()") }
    func seek(_ s: Double) {
        jumps += 1
        run("M.jump(\(s), \(jumps))")
    }
    func rate(_ r: Float) { run("M.rate = \(r); M.fit()") }
    func volume(_ v: Float) { run("M.volume = \(v); M.fit()") }
    func limit(_ h: Int) { run("M.limit(\(h))") }
    func track(_ id: String) {
        guard let d = try? JSONEncoder().encode(id) else { return }
        run("M.track = \(String(decoding: d, as: UTF8.self)); M.fit()")
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError e: Error) {
        if (e as NSError).code != NSURLErrorCancelled { failed?(e) }
    }
    func webView(_: WKWebView, didFail _: WKNavigation!, withError e: Error) {
        if (e as NSError).code != NSURLErrorCancelled { failed?(e) }
    }
    // What an advertisement leads to belongs in the browser, whether it asks for a window or for this place.
    func webView(
        _: WKWebView, createWebViewWith _: WKWebViewConfiguration, for a: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if let u = a.request.url, u.scheme == "https" { NSWorkspace.shared.open(u) }
        return nil
    }
    func webView(_: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard a.navigationType == .linkActivated, a.targetFrame?.isMainFrame ?? false, let u = a.request.url,
            u.scheme == "https"
        else { return .allow }
        NSWorkspace.shared.open(u)
        return .cancel
    }
    func webViewWebContentProcessDidTerminate(_: WKWebView) { failed?(Fault.slow) }

    /// Only YouTube's own player is spoken to (`movie_player`, what its buttons call too); it is asked for its state
    /// five times a second.
    private static let script = #"""
        (() => {
          const M = window.vidimus = { ...VIDIMUS, jumps: 0 }, say = o => window.webkit.messageHandlers.vidimus.postMessage(o);
          const css = document.createElement('style');
          css.textContent = `html, body { background: #000 !important; overflow: hidden !important; } * { visibility: hidden !important; cursor: default !important; }
            body :has(#movie_player video), #movie_player, #movie_player :has(> video) { visibility: visible !important; position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important;
              max-width: none !important; max-height: none !important; margin: 0 !important; padding: 0 !important; transform: none !important; contain: none !important; overflow: visible !important; background: #000 !important; border-radius: 0 !important; z-index: 2147483646 !important; }
            #movie_player video { visibility: visible !important; position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important; transform: none !important; object-fit: contain !important; }
            /* An advertisement stands there as YouTube shows it, its Skip and its links to be pressed. */
            html.vidimus-ad .video-ads { visibility: visible !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; }
            html.vidimus-ad .video-ads * { visibility: visible !important; cursor: revert !important; }
            html.vidimus-ad .ytp-skip-ad-button { opacity: 1 !important; }
            /* The advertiser's card is measured by the page's own layout and stands here cut to a strip; the name and the link are beside «Sponsored» as well. */
            html.vidimus-ad .ytp-ad-player-overlay-layout__player-card-container { display: none !important; }`;
          document.documentElement.appendChild(css);
          // Nothing plays by itself: until Play is pressed the page is answered as by a browser that forbids autoplay.
          const start = HTMLMediaElement.prototype.play;
          HTMLMediaElement.prototype.play = function () { return M.want ? start.call(this) : Promise.reject(new DOMException('', 'NotAllowedError')); };
          // The keyboard's play key goes to the app and not to the page, or the two would undo each other.
          if (navigator.mediaSession) {
            const set = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession);
            for (const k of ['play', 'pause']) set(k, () => say({ key: true }));
            navigator.mediaSession.setActionHandler = () => {};
          }
          const player = () => { const m = document.getElementById('movie_player'); return m && m.getPlayerResponse && m.getPlayerResponse() ? m : null; };
          const ad = m => m.classList.contains('ad-showing'), film = m => m.querySelector('video');
          const name = t => { try { return t.getLanguageInfo().id; } catch { return ''; } };
          const tall = { hd2160: 2160, hd1440: 1440, hd1080: 1080, hd720: 720, large: 480, medium: 360, small: 240, tiny: 144 };
          const pick = l => { const k = l.filter(x => tall[x]); return k.find(x => !M.most || tall[x] <= M.most) || k.pop() || ''; };
          M.limit = n => { M.most = n; const m = player(); if (!m || !set) return; best = pick(m.getAvailableQualityLevels()); if (best && m.getPlaybackQuality() !== best) m.setPlaybackQualityRange(best, best); };
          let set = false, still = 0, shows = false, best = '', low = 0, ticks = 0, asked = false, seen = false;
          M.go = () => { const m = player(); if (!m) return; if (M.want) m.playVideo(); else m.pauseVideo(); tick(); };
          M.jump = (s, n) => { M.jumps = n; M.at = s; const m = player(); if (m && film(m) && film(m).readyState > 0 && !ad(m)) { m.seekTo(s, true); M.at = null; } };
          M.fit = () => {
            const m = player(); if (!m) return;
            m.setVolume(Math.round(M.volume * 100)); if (M.volume > 0) m.unMute(); else m.mute();
            if (!M.live && m.getPlaybackRate() !== M.rate) m.setPlaybackRate(M.rate); else if (M.live) film(m).playbackRate = M.rate;
            const all = m.getAvailableAudioTracks ? m.getAvailableAudioTracks() : [], t = M.track && all.find(t => name(t) === M.track);
            if (t && name(m.getAudioTrack()) !== M.track) m.setAudioTrack(t);
          };
          function tick() {
            const m = player(); if (!m) return;
            const s = m.getPlayerResponse().playabilityStatus;
            if (s && s.status !== 'OK') { say({ refused: s.reason || '' }); return; }
            const v = film(m), d = m.getVideoData(); if (!v) return;
            // At its end the page goes on to another video; here the end is the end.
            if (d && d.video_id && d.video_id !== M.id) { M.want = false; v.pause(); return; }
            // Until Play is pressed an advertisement waits unseen, as the film does.
            const on = ad(m), seenAd = on && (M.want || v.currentTime > 0);
            if (seenAd !== shows) { shows = seenAd; document.documentElement.classList.toggle('vidimus-ad', shows); }
            if (on) { still = M.want && v.paused ? still + 1 : 0; if (still > 5) { still = 0; m.playVideo(); } say({ ad: shows, paused: v.paused }); return; }
            const levels = m.getAvailableQualityLevels();
            if (!set && v.readyState > 0 && levels.length) {
              set = true; M.fit();
              best = pick(levels);
              // Asked for what it already has, the page loads the picture anew and blinks black.
              if (best && m.getPlaybackQuality() !== best) m.setPlaybackQualityRange(best, best);
              const next = document.querySelector('.ytp-autonav-toggle-button[aria-checked="true"]'); if (next) next.click();
              if (M.at !== null && !M.live && Math.abs(v.currentTime - M.at) > 1.5) m.seekTo(M.at, true);
              M.at = null;
            }
            if (!set) return;
            // Stopped by the page itself («Continue watching?»): a second of that, and it goes on.
            still = M.want && v.paused && !v.ended ? still + 1 : 0; if (still > 5) { still = 0; m.playVideo(); }
            if (M.want && best && m.getPlaybackQuality() !== best) { if (++low === 25) m.setPlaybackQualityRange(best, best); } else low = 0;
            if (v.seeking) return;
            // The picture is told of when it is drawn, not when it is loaded: WebKit draws nothing until the page is nearly whole (measured: over a second of
            // grey), and runs no animation frames till then. The page begins with
            // its player in a makeshift place and moves it into its own, a blink of black; so that is waited for too (the blink lasts up to 0.2 s after the move), and the best height, three seconds at most.
            // A window out of sight has no frames at all: nobody sees it, so nothing is waited for.
            ticks++; if (document.hidden && v.readyState > 1) seen = true;
            if (!seen && !asked && v.readyState > 1 && ((m.closest('ytd-player') && (!best || m.getPlaybackQuality() === best)) || ticks > 15)) { asked = true; setTimeout(() => requestAnimationFrame(() => requestAnimationFrame(() => { seen = true; tick(); })), 250); }
            const p = M.live && m.getProgressState ? m.getProgressState() : null; let loaded = v.currentTime;
            for (let i = 0; i < v.buffered.length; i++) if (v.buffered.start(i) <= v.currentTime + 1 && v.buffered.end(i) >= v.currentTime) loaded = v.buffered.end(i);
            say({ jumps: M.jumps, at: p ? p.current : v.currentTime, from: p ? p.seekableStart : 0, to: p ? p.seekableEnd : v.duration, loaded: p ? p.loaded : loaded, height: seen && v.readyState > 1 ? v.videoHeight : 0,
                  paused: v.paused, starved: v.readyState < 3, ended: v.ended, track: m.getAudioTrack ? name(m.getAudioTrack()) : '', levels: levels.map(l => tall[l]).filter(Boolean) });
          }
          setInterval(tick, 200);
          for (const e of ['timeupdate', 'playing', 'pause', 'ended', 'seeked', 'loadeddata']) document.addEventListener(e, tick, true);
        })();
        """#
}
