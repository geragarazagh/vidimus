import AppKit

/// The app from a terminal, for people, agents and checks: one line in, one line out, through a port only this Mac
/// reaches.
@MainActor final class Control {
    nonisolated static let name = "com.geragaraza.vidimus.control"
    nonisolated static let help = """
        usage: vidimus-cli COMMAND      (the app must be open, but for markdown)
          status                    what is shown and what plays, as JSON
          open LINK                 any YouTube link: a video, a stream, a channel, a playlist
          accounts                  the accounts signed in to: id, name, handle, what each has
          later | liked | home | shorts | history | subscriptions | playlists  [ACCOUNT]       a screen of one account (its id, name or handle; none: the acting one)
          list NAME | tab NAME | filter NAME      one of the acting account's playlists; a shelf of the channel shown; a search filter, the same again takes it off
          find WORDS                in the list or channel shown; no words: all of it again
          search WORDS | channel LINK | downloads | settings [shortcuts] | back | forward | refresh
          rows                      the list on the screen: number, id, length, title, channel, info
          play NUMBER               a video of that list
          aside NUMBER | tabs | tab NUMBER | shut NUMBER      a video of that list in a tab behind; the tabs, one of them, closing one
          new-tab | reopen | double NUMBER | move NUMBER PLACE      a new tab, the last closed one back, a copy, another place in the strip
          windows | window NUMBER | new-window | out NUMBER | merge      the windows (all the rest is about the front one), one of them, a new one, a tab into a window of its own, all into this one
          next | previous           the open video's neighbours in the list it was opened from
          tracks | track ID         its sounds, one of them (en.4)
          toggle | seek SECONDS | full on|off | small       (small: into the system's little window and back)
          speed N | faster [N] | slower [N]      0.25 to 2, a downloaded video to 3; the tab keeps it for its next videos
          default-speed [N]         what a new tab begins at
          volume N|+N|-N | mute on|off      in per cent
          shortcuts [default]       the keys: action, amount, key; `default` brings back those it came with
          shortcut KEYS ACTION [AMOUNT] [everywhere]      ctrl+alt+shift+cmd and a key: `shortcut ctrl+3 speed 1.5`, `shortcut alt+up louder 10`; everywhere: in other apps too;
                                    `shortcut KEYS off` takes it away. Actions: \(Shortcut.Act.allCases.map(\.rawValue).joined(separator: ", "))
          quality [HEIGHT|auto]     the heights of the open video; one not to go over, for every video
          subtitles [off|original|LANGUAGE]      what stands on the picture now; which to show (uk: written, or translated by the Mac)
          sponsors                  the sponsor it is in now, if any; `skip` goes over it, `undo` takes back the last change, whatever it was
          loop on|off | onwards on|off      the open video again and again; the next of a list by itself
          comments | chat | chapters       what stands beside the video, under it and in it
          download ID [HEIGHT|audio|subtitles|cover] [FROM-TO]       a video of the screen, or any by its number; without more, as the settings say; FROM and TO in seconds
          download-list             all of the playlist shown, into a folder of its name
          files                     what is on the disk and what is on its way
          markdown-folder [PATH|default]      where those files go; default: Downloads
          markdown LINK…            each video's file with description, transcript and comments; prints the paths, and on stderr what did not come (then exit 1, the file is there all the same); needs no window
          update                    looks for a newer version and installs it
          --version | --help
        """
    private static var lib: Library { .front }
    init() {
        let port = CFMessagePortCreateLocal(
            nil, Self.name as CFString,
            { _, _, d, _ in
                let w = (d as Data?).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
                let out = MainActor.assumeIsolated { Control.answer(w) }
                return Unmanaged.passRetained(Data(out.utf8) as CFData)
            }, nil, nil)
        if let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
        }
    }
    nonisolated private static func fail(_ s: String) -> Never {
        FileHandle.standardError.write(Data((s + "\n").utf8))
        exit(1)
    }
    nonisolated static func ask(_ w: [String]) -> Never {
        if ["-h", "--help", "help"].contains(w[0]) {
            print(help)
            exit(0)
        }
        if w[0] == "--version" {  // Called by its link in ~/.local/bin the program does not know its own bundle.
            let app = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            print(app.flatMap(Bundle.init(url:))?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
            exit(0)
        }
        if w[0] == "markdown" {
            let ids = w.dropFirst().compactMap {
                $0.firstMatch(of: #/(?:v=|youtu\.be\/|live\/|shorts\/|^)([A-Za-z0-9_-]{11})(?:$|[^A-Za-z0-9_-])/#).map {
                    String($0.1)
                }
            }
            guard !ids.isEmpty, ids.count == w.count - 1 else { fail("markdown LINK…") }
            Task.detached {
                var bad = false
                for i in ids {
                    do {
                        let m = try await Markdown.file(Video(id: i, title: ""))
                        print(m.file.path)
                        if !m.lacks.isEmpty {
                            bad = true
                            FileHandle.standardError.write(
                                Data("\(i): did not come: \(m.lacks.joined(separator: ", "))\n".utf8))
                        }
                    } catch {
                        bad = true
                        FileHandle.standardError.write(
                            Data("\(i): \((error as? Fault)?.mark ?? error.localizedDescription)\n".utf8))
                    }
                }
                exit(bad ? 1 : 0)
            }
            dispatchMain()
        }
        if w[0] == "update" { Updates.run { send([$0]) } }
        guard let s = send(w) else { fail("Vidimus is not open, or did not answer.") }
        if s.hasPrefix("!") { fail(String(s.dropFirst())) }
        print(s)
        exit(0)
    }
    /// One line to the running app and its answer; nil: it is not open, or silent.
    nonisolated private static func send(_ w: [String]) -> String? {
        guard let p = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        var back: Unmanaged<CFData>?
        let r = CFMessagePortSendRequest(
            p, 0, ((try? JSONEncoder().encode(w)) ?? Data()) as CFData, 3, 5, CFRunLoopMode.defaultMode.rawValue, &back)
        guard r == kCFMessagePortSuccess, let d = back?.takeRetainedValue() as Data? else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    private static func shortcut(_ a: [String]) -> String {
        let k = Keys.shared
        guard a.count >= 2, let (code, m) = Keycap.read(a[0]) else {
            return "!shortcut KEYS ACTION [AMOUNT] [everywhere], KEYS as ctrl+3, shift+., alt+up, space"
        }
        if a[1] == "off" {
            guard a.count == 2, let s = k.at(code, m) else { return "!\(a[0]) does nothing" }
            k.remove(s.id)
            return ""
        }
        guard let act = Shortcut.Act(rawValue: a[1]) else {
            return "!no action \(a[1]): \(Shortcut.Act.allCases.map(\.rawValue).joined(separator: ", "))"
        }
        var more = Array(a.dropFirst(2))
        let wide = more.last == "everywhere"
        if wide { more.removeLast() }
        var v = act.usual
        if let x = more.first {
            guard more.count == 1, let n = Double(x), let l = act.limits, l.contains(n) else {
                return
                    "!\(act.rawValue): \(act.limits.map { "from \($0.lowerBound) to \($0.upperBound)" } ?? "takes no amount")"
            }
            v = n
        }
        if let why = Keys.taken(code, m) { return "!" + why }
        let s = Shortcut(act, v, code, m)
        if wide, !s.mayBeWide {
            return
                "!everywhere: with ctrl, alt or cmd, and not for \(Shortcut.Act.allCases.filter { !$0.far }.map(\.rawValue).joined(separator: ", "))"
        }
        // The same key again is set anew where it stands.
        let id = k.at(code, m).flatMap { $0.act == act ? $0.id : nil } ?? k.add(act, v)
        if let v { k.amount(id, v) }
        guard k.give(id, code, m) else { return "!" + (k.refused ?? "") }
        let was = k.refused
        k.wide(id, wide)
        return k.refused.map { "!" + $0 } ?? was ?? ""
    }
    private static func answer(_ w: [String]) -> String {
        let p = lib.player
        let rest = w.dropFirst().joined(separator: " ")
        switch w.first {
        case "status": break
        case "update":
            Updates.shared.ask()
            return ""
        case "update-steps": return Updates.shared.answer
        case "open", "channel":
            guard let u = URL(string: rest), lib.open(u) else { return "!not a link this app opens: \(rest)" }
        case "accounts":
            return Store.shared.people.map { c in
                let h = Store.shared.has[Person(c.id)] ?? Has()
                return
                    "\(c.id)\t\(c.name)\t\(c.handle)\t\(lib.signed.contains(Person(c.id)) ? "in" : "out")\thome \(h.home), shorts \(h.shorts), history \(h.history) (on \(h.records)), subscriptions \(h.follows.count), playlists \(h.decks.map(\.name).joined(separator: "; "))"
            }.joined(separator: "\n")
        case "later", "liked", "home", "shorts", "history", "subscriptions", "playlists":
            guard let who = rest.isEmpty ? lib.active : Person.find(rest) else { return "!\(w[0]) ACCOUNT of accounts" }
            lib.go(
                w[0] == "later"
                    ? .list(who, .later) : w[0] == "liked" ? .list(who, .liked) : .part(who, Part(rawValue: w[0])!))
        case "list":
            guard let p = lib.active,
                let d = Store.shared.has[p]?.decks.first(where: { $0.name == rest || $0.id == rest })
            else { return "!list NAME of accounts" }
            lib.go(.list(p, .other(d.id)))
        case "tab" where Tab(rawValue: rest) != nil:
            guard case .channel = lib.screen else { return "!no channel is shown" }
            lib.tab(Tab(rawValue: rest)!)
        case "filter":
            guard let f = lib.shown, let s = f.sieves.flatMap(\.all).first(where: { $0.name == rest }) else {
                return
                    "!filter NAME: \(lib.shown?.sieves.map { "\($0.name): " + $0.all.map { ($0.on ? "*" : "") + $0.name }.joined(separator: ", ") }.joined(separator: "; ") ?? "")"
            }
            lib.sieve(s)
        case "find":
            guard lib.place != nil else { return "!nothing to look through is shown" }
            lib.here = true
            lib.query = rest
            lib.search()
        case "search":
            lib.query = rest
            lib.search()
        case "downloads": lib.go(.downloads)
        case "settings":
            Settings.show(keys: rest == "shortcuts")
            return "\(Settings.number)"
        case "back": lib.goBack()
        case "forward": lib.goForward()
        case "refresh": lib.refresh(asked: true)
        case "rows":
            return lib.listed.enumerated().map { n, i in
                switch i {
                case .video(let v):
                    "\(n + 1)\t\(v.id)\t\(v.live ? "live" : v.length)\t\(v.title)\t\(v.channel)\t\(v.info)"
                case .channel(let c): "\(n + 1)\t\(c.id)\tchannel\t\(c.name)\t\(c.handle)\t\(c.subs)"
                case .deck(let d): "\(n + 1)\t\(d.id)\tplaylist\t\(d.name)\t\(d.count)\t\(d.info)"
                case .post(let p):
                    "\(n + 1)\t\(p.id)\tpost\t\(p.text.prefix(80).replacing("\n", with: " "))\t\(p.when)\t\(p.likes)"
                case .day(let d): "\(n + 1)\t\tday\t\(d)"
                case .file(let k, let v): "\(n + 1)\t\(k)\tfile\t\(v.title)\t\(v.channel)"
                }
            }.joined(separator: "\n")
        case "play":
            guard let n = Int(rest), case let i = lib.listed, i.indices.contains(n - 1) else {
                return "!play NUMBER of the list on the screen"
            }
            switch i[n - 1] {
            case .video(let v): lib.watch(v)
            case .channel(let c): lib.go(.channel(c.id))
            case .deck(let d): lib.go(.playlist(d.id))
            default: return "!that row is not opened"
            }
        case "aside":
            let i = lib.listed
            guard let n = Int(rest), i.indices.contains(n - 1) else { return "!aside NUMBER of the list on the screen" }
            switch i[n - 1] {
            case .video(let v): lib.aside(v)
            case .channel(let c): lib.aside(.channel(c.id), name: c.name)
            case .deck(let d): lib.aside(.playlist(d.id), name: d.name)
            default: return "!that row is not opened"
            }
        case "tabs":
            return lib.leaves.enumerated().map {
                "\($0 + 1)\t\($1 === lib.leaf ? "*" : " ")\t\($1.own.player.playing ? "playing" : "still")\t\(lib.name($1))"
            }.joined(separator: "\n")
        case "new-tab": lib.nav.new()
        case "windows":
            return Desk.shared.frames.enumerated().map {
                "\($0 + 1)\t\($1.lib === lib ? "*" : " ")\t\($1.lib.leaves.count) tabs\t\(lib.name($1.lib.leaf))\t\(NSStringFromRect($1.window.frame))\t\($1.window.windowNumber)"
            }.joined(separator: "\n")
        case "window":
            let f = Desk.shared.frames
            guard let n = Int(rest), f.indices.contains(n - 1) else { return "!window NUMBER of windows" }
            f[n - 1].window.makeKeyAndOrderFront(nil)
        case "new-window": Desk.shared.shell.newWindow()
        case "out":
            guard let n = Int(rest), lib.leaves.indices.contains(n - 1), lib.leaves.count > 1 else {
                return "!out NUMBER of tabs, of two or more"
            }
            Desk.shared.out(lib.leaves[n - 1], of: lib)
        case "merge": Desk.shared.merge(into: lib)
        case "reopen": lib.nav.reopen()
        case "double":
            guard let n = Int(rest), lib.leaves.indices.contains(n - 1) else { return "!double NUMBER of tabs" }
            lib.nav.double(lib.leaves[n - 1])
        case "move":
            guard w.count == 3, let n = Int(w[1]), let m = Int(w[2]), lib.leaves.indices.contains(n - 1),
                lib.leaves.indices.contains(m - 1)
            else { return "!move NUMBER PLACE of tabs" }
            lib.nav.move(lib.leaves[n - 1], to: m - 1)
        case "tab", "shut":
            guard let n = Int(rest), lib.leaves.indices.contains(n - 1) else { return "!\(w[0]) NUMBER of tabs" }
            if w[0] == "tab" { lib.select(lib.leaves[n - 1]) } else { lib.shut(lib.leaves[n - 1]) }
        case "next", "previous":
            guard lib.neighbour(w[0] == "next" ? 1 : -1) != nil else { return "!no \(w[0]) video" }
            lib.step(video: w[0] == "next" ? 1 : -1)
        case "tracks":
            return p.tracks.map {
                "\($0.id)\t\($0.id == p.track || (p.track == nil && $0.original) ? "*" : " ")\t\($0.name)"
            }.joined(separator: "\n")
        case "track":
            guard let t = p.tracks.first(where: { $0.id == rest }) else { return "!track ID of tracks" }
            p.hear(t)
        case "toggle": p.toggle()
        case "seek":
            guard let s = Double(rest), s.isFinite, p.video != nil else {
                return "!seek SECONDS, while a video is open"
            }
            p.seek(s)
        case "speed":
            guard p.video != nil else { return "!no video is open" }
            guard let s = Float(rest), (Player.slowest...p.fastest).contains(s) else {
                return "!speed \(Player.slowest) to \(p.fastest)"
            }
            p.speed(s)
        case "faster", "slower":
            guard p.video != nil else { return "!no video is open" }
            guard let s = rest.isEmpty ? 0.25 : Float(rest), (0.01...2).contains(s) else { return "!\(w[0]) 0.01 to 2" }
            p.faster(w[0] == "faster" ? s : -s)
        case "default-speed":
            if !rest.isEmpty {
                guard let s = Float(rest), (0.25...2).contains(s) else { return "!default-speed 0.25 to 2" }
                Choice.speed = s
            }
            return "\(Choice.speed)"
        case "volume":
            guard let n = Float(rest), abs(n) <= 100 else { return "!volume N, +N or -N, per cent" }
            if rest.hasPrefix("+") || rest.hasPrefix("-") { p.louder(n / 100) } else { p.loud(n / 100) }
            return "\(Int((p.volume * 100).rounded()))"
        case "mute" where ["on", "off"].contains(rest): p.muted = rest == "on"
        case "shortcuts":
            if rest == "default" {
                Keys.shared.reset()
            } else if !rest.isEmpty {
                return "!shortcuts, or shortcuts default"
            }
            return Keys.shared.all.map { s in
                "\(s.act.rawValue)\t\(s.value.map(s.act.told) ?? "")\t\(s.keys ?? "none")\(s.wide == true ? "\teverywhere" : "")"
            }.joined(separator: "\n")
        case "shortcut": return shortcut(Array(w.dropFirst()))
        case "full" where ["on", "off"].contains(rest):
            guard lib.watching != nil else { return "!no video is open" }
            lib.whole = rest == "on"
        case "small":
            guard p.shrinks else { return "!no picture that could go there" }
            p.shrink()
        case "quality":
            if rest.isEmpty {
                return
                    "chosen \(p.most == 0 ? "auto" : "\(p.most)")\nhas \(p.heights.map(String.init).joined(separator: " "))\nplays \(p.height)"
            }
            guard let h = rest == "auto" ? 0 : Int(rest) else { return "!quality HEIGHT or auto" }
            p.limit(h)
        case "subtitles":
            if rest.isEmpty {
                return
                    "\(p.subtitles ? p.wording ?? "original" : "off"), can translate into \(p.able.sorted().joined(separator: " "))\n\(p.place.line)"
            }
            if rest == "off" { p.subtitles = false } else { p.read(in: rest == "original" ? nil : rest, nil) }
        case "sponsors": return p.gap.map { "\($0.from)-\($0.to), offered \(p.offers)" } ?? "none now"
        case "skip":
            guard p.gap != nil else { return "!no sponsor now" }
            p.pass()
        case "undo": lib.undo.undo()
        case "markdown-folder":
            if rest == "default" {
                Choice.notes = nil
            } else if !rest.isEmpty {
                var dir: ObjCBool = false
                guard rest.hasPrefix("/"), FileManager.default.fileExists(atPath: rest, isDirectory: &dir),
                    dir.boolValue
                else { return "!markdown-folder PATH of a folder, whole" }
                Choice.notes = rest
            }
            return Markdown.folder.path
        case "loop" where ["on", "off"].contains(rest): p.loops = rest == "on"
        case "onwards" where ["on", "off"].contains(rest): Choice.onwards = rest == "on"
        case "chat":
            return (lib.watching?.chat ?? []).map {
                "\($0.at.map { clock(Int(max(0, $0))) } ?? "")\t\($0.author)\t\($0.paid ?? "")\t\($0.gone == true ? "deleted" : "")\t\($0.text)"
            }.joined(separator: "\n")
        case "chapters":
            return (lib.watching?.chapters ?? []).map { "\(clock(Int($0.at)))\t\($0.title)" }.joined(separator: "\n")
        case "comments":
            return (lib.watching?.comments ?? []).map {
                "\($0.author)\t\($0.when)\t\($0.likes)\t\($0.replies)\t\($0.text.replacing("\n", with: " "))"
            }.joined(separator: "\n")
        case "download":
            let a = Array(w.dropFirst())
            guard let id = a.first, id.wholeMatch(of: #/[A-Za-z0-9_-]{11}/#) != nil else {
                return "!download ID [HEIGHT|audio|subtitles|cover] [FROM-TO]"
            }
            let v =
                lib.listed.compactMap(\.video).first { $0.id == id } ?? lib.watching.flatMap {
                    $0.video.id == id ? $0.video : nil
                } ?? Video(id: id, title: "")
            var x = Want()
            for s in a.dropFirst() {
                if let n = Int(s) {
                    x.most = n
                } else if let k = ["audio": Want.Kind.sound, "subtitles": .words, "cover": .cover][s] {
                    x.kind = k
                } else if let m = s.wholeMatch(of: #/([0-9.]+)-([0-9.]+)/#), let from = Double(m.1),
                    let to = Double(m.2), to > from
                {
                    x.from = from
                    x.to = to
                } else {
                    return "!not understood: \(s)"
                }
            }
            Shelf.shared.want([v], x)
        case "download-list":
            switch lib.screen {
            case .list, .playlist: lib.download(lib.screen, lib.title(lib.screen))
            default: return "!no playlist is shown"
            }
        case "files":
            return Shelf.shared.saved.map { "\($0.id)\t\($0.facts)\t\(Shelf.shared.url($0).path)" }.joined(
                separator: "\n")
                + Shelf.shared.under.map { "\n\($0.key)\t\($0.value.fault ?? "\(Int($0.value.part * 100))%")" }.joined()
        #if CHECK
            case "choose":
                Task {
                    let l = (try? await YouTube.shared.channels(Person.all[0])) ?? []
                    lib.notice = (SignIn.choose(l) ?? []).map { "\($0.name) \($0.page ?? "own")" }.joined(
                        separator: "; ")
                }
        #endif
        default: return "!unknown: \(w.first ?? "")\n" + help
        }
        let screen =
            switch lib.screen {
            case .blank: "blank"
            case .list(let p, .other(let i)): "list \(i) \(p.id)"
            case .list(let p, let l): "\(l == .later ? "later" : "liked") \(p.id)"
            case .part(let p, let x): "\(x.rawValue) \(p.id)"
            case .playlist(let i): "playlist \(i)"
            case .search(let q): "search \(q)"
            case .channel(let c): "channel \(c)"
            case .downloads: "downloads"
            case .watch(let v, _): "watch \(v.id)"
            }
        let o: [String: Any] = [
            "screen": screen, "shown": lib.listed.count, "loading": lib.shown?.loading ?? false,
            "listFault": lib.shown?.fault?.mark ?? "", "signedIn": lib.signed.map(\.id).sorted(),
            "active": lib.active?.id ?? "",
            "video": p.video?.id ?? "", "title": lib.watching?.video.title ?? "", "playing": p.playing,
            "waiting": p.waiting, "ended": p.ended, "position": (p.place.seconds * 100).rounded() / 100,
            "length": p.place.length, "height": p.height, "speed": p.rate, "volume": Int((p.volume * 100).rounded()),
            "muted": p.muted, "live": p.live, "track": p.track ?? "", "next": lib.neighbour(1)?.id ?? "",
            "previous": lib.neighbour(-1)?.id ?? "",
            "took": (p.took * 100).rounded() / 100, "fault": p.fault ?? "", "site": p.bySite, "lent": p.lent,
            "soon": p.soon?.why ?? "", "comments": lib.watching?.comments.count ?? 0,
            "chat": lib.watching?.chat.count ?? 0, "full": lib.whole, "notice": lib.notice ?? "",
            "signedOut": lib.dead?.id ?? "", "recommended": lib.watching?.offered.count ?? 0,
            "liked": lib.watching?.liked as Any? ?? NSNull(), "disliked": lib.watching?.disliked as Any? ?? NSNull(),
            "follows": lib.watching?.page?.follow?.on ?? lib.shown?.follow?.on as Any? ?? NSNull(),
        ]
        return String(
            decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]))
                ?? Data(), as: UTF8.self)
    }
}
