import AVFoundation
import AVKit
import AppKit
import ImageIO
import MediaPlayer
import Observation
@preconcurrency import Translation

/// Where the video is: apart from the rest, since it changes several times a second and only the timeline looks at it.
@MainActor @Observable final class Place {
    var seconds = 0.0
    var length = 0.0
    var from = 0.0
    var loaded = 0.0
    var line = ""
}

@MainActor @Observable final class Player {
    /// To choose from beside those that have a key.
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    var speeds: [Float] { Set(Self.speeds + Keys.shared.speeds + [rate]).filter { $0 <= fastest }.sorted() }
    private(set) var video: Video?
    private(set) var reel: Reel?
    private(set) var playing = false
    private(set) var waiting = false
    private(set) var ended = false
    /// Opened and neither played nor moved yet: its cover stands, and no first picture takes the cover's place by
    /// itself.
    private(set) var fresh = true
    private(set) var height = 0  // 0 until the first picture has come
    private(set) var track: String?  // the dub chosen for this video; nil is the sound as it was recorded
    /// Of a downloaded file without a connection: those that lie in it.
    private var inFile: [Track] = []
    var tracks: [Track] { reel?.tracks ?? inFile }
    @ObservationIgnored private var louds: [String: Double] = [:]
    @ObservationIgnored private var picked = false  // a sound was chosen by hand: the settings say nothing more
    /// The first of the preferred languages the video speaks, if the settings ask for one; spoken in it already, or in
    /// none of them: the recorded sound.
    private func wanted(_ r: Reel) -> String? {
        guard Choice.audio, !picked, let own = r.tracks.first(where: \.original) else { return track }
        func speaks(_ t: Track, _ l: String) -> Bool {
            let c = t.id.split(separator: ".").first.map(String.init) ?? t.id
            return c == l || Tongue.base(c) == Tongue.base(l)
        }
        for l in Choice.languages {
            if speaks(own, l) { return nil }
            if let t = r.tracks.first(where: { speaks($0, l) }) { return t.id }
        }
        return nil
    }
    private(set) var fault: String?
    /// It has not begun yet: YouTube is asked again until it has. Play pressed meanwhile (`wants`) is kept: then it
    /// plays from its beginning, else its first picture stands.
    private(set) var soon: Soon?
    /// YouTube refused it to a guest: under a sign-in it may play.
    private(set) var barred = false
    private(set) var rate: Float = 1
    /// The speed chosen in this tab: the next video opened in it goes on so, a new tab begins at the usual one. 3×
    /// chosen in a downloaded film is kept through a stream, which goes to 2×.
    private(set) var chosen: Float?
    var pace: Float { chosen ?? Choice.speed }
    /// The keys ask for the controls to be seen: counted, so that each time is heard.
    var called = 0
    private(set) var volume: Float = settings.object(forKey: "volume") as? Float ?? 1
    var muted = false { didSet { level() } }
    var subtitles = settings.bool(forKey: "subtitles") {
        didSet {
            if subtitles { lapsed = false }
            if !lapsed { settings.set(subtitles, forKey: "subtitles") }
            words()
        }
    }
    /// They did not come for this video: off here, so that a press asks again, and on for the next one.
    @ObservationIgnored private var lapsed = false
    /// The language they are read in, for every video from now on (nil: as it is spoken), or another of this video's
    /// own.
    private(set) var wording = settings.string(forKey: "wording")
    private(set) var worded: Caption?
    /// The languages whose words were saved with a downloaded file; the first is the one spoken.
    private var savedWords: [String] = []
    /// The language of the video itself, as far as its subtitles tell.
    var spoken: String? { (reel?.caption?.lang ?? savedWords.first).map(Tongue.base) }
    func has(_ l: String) -> Bool { written(l) != nil || savedWords.contains { Tongue.base($0) == Tongue.base(l) } }
    /// Subtitles somebody has written in this language; none: those as it is spoken stand in.
    func written(_ l: String) -> Caption? {
        reel?.captions.first { !$0.machine && Tongue.base($0.lang) == Tongue.base(l) }
    }
    func read(in l: String?, _ c: Caption?) {
        worded = c
        Self.declined = Self.declined.filter { !$0.hasSuffix(">" + (l ?? "-")) }
        partial = false
        if c == nil {
            wording = l
            settings.set(l, forKey: "wording")
        }
        cues = []
        if subtitles { words() } else { subtitles = true }
    }
    /// The one that played last: the play key and the system's panel are its, and when another begins, it stops.
    private(set) static weak var front: Player?
    private func ahead() {
        if let f = Self.front, f !== self { f.pause() }
        Self.front = self
        volume = settings.object(forKey: "volume") as? Float ?? 1
        level()
    }
    let place = Place(), surface = Surface(), scenes = Scenes()
    var live: Bool { reel?.live == true && local == nil }

    @ObservationIgnored private var av: AVPlayer?
    @ObservationIgnored private var item: AVPlayerItem?
    /// YouTube's own page in the player's place, and that this video goes that way: a guest was not given it.
    @ObservationIgnored private var site: Site?
    @ObservationIgnored private(set) var bySite = false
    @ObservationIgnored private var cause: Error?
    /// It plays from the files an account was given, since a guest was refused.
    @ObservationIgnored private(set) var lent = false
    /// The accounts YouTube's own page may be opened under, the best first (tabs.swift, `lenders`).
    @ObservationIgnored var under: () -> [Person] = { Person.all }
    private var local: URL?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var ends: [NSObjectProtocol] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    private var cues: [Cue] = []
    @ObservationIgnored private var cueWork: Task<Void, Never>?
    @ObservationIgnored private var tries = 0
    /// The line is dead: till when it is waited for.
    @ObservationIgnored private var lostAt: Date?
    @ObservationIgnored private weak var failed: AVPlayerItem?
    @ObservationIgnored private var asked = Date.now
    private(set) var wants = false  // it is to play, whatever the line does
    /// From the click to the moving picture, for checks.
    private(set) var took = 0.0

    // MARK: ready ahead

    /// The video under the pointer is made ready with its first picture, so that a click finds it waiting.
    @MainActor private struct Ready {
        var id: String, reel: Reel, louds: [String: Double], heights: [Int], player: AVPlayer, item: AVPlayerItem,
            lent = false
    }
    @ObservationIgnored private var ready: Ready?
    @ObservationIgnored private var making: (id: String, task: Task<Ready, Error>)?
    func prepare(_ v: Video) {
        guard v.id != video?.id, ready?.id != v.id, making?.id != v.id, Shelf.shared.file(v.id) == nil else { return }
        // One that a click is already waiting for is not to be broken off by the pointer going on to another row.
        if let m = making, m.id != video?.id { m.task.cancel() }
        ready = nil
        let t = Task {
            if await YouTube.shared.isShut { throw Fault.shut }
            return try await make(v.id, fresh: false, ahead: true)
        }
        making = (v.id, t)
        Task {
            let r = try? await t.value
            if making?.id == v.id {
                ready = r
                making = nil
            }
        }
    }
    private func make(_ id: String, fresh: Bool, ahead: Bool = false) async throws -> Ready {
        let r: Reel
        let list: Playlist
        var lent = false
        // What a guest is refused an account may still have; while the guest is known to be shut out he is not asked
        // again, that would only last longer.
        // Not for the pointer passing over a list: an account is asked only for what is opened.
        let shut = await YouTube.shared.isShut
        if shut, !ahead, let l = try await YouTube.shared.lent(id, under()) {
            (r, list) = l
            lent = true
        } else if shut, ahead || !fresh {
            throw Fault.shut
        } else {
            do {
                let x = try await YouTube.shared.reel(id, fresh: fresh)
                (r, list) = (x, try await YouTube.shared.playlist(x))
            } catch let e as Fault {
                switch e {
                case .shut, .refused: break
                default: throw e
                }
                guard !ahead, let l = try await YouTube.shared.lent(id, under()) else { throw e }
                (r, list) = l
                lent = true
            }
        }
        try Task.checkCancellation()
        let a = AVURLAsset(url: URL(string: "vidimus://\(id)/list.m3u8")!)
        let l = Loader(list.text(Choice.height), list.files)
        a.resourceLoader.setDelegate(l, queue: Loader.queue)
        objc_setAssociatedObject(a, &Self.keeps, l, .OBJC_ASSOCIATION_RETAIN)  // the asset holds its delegate weakly
        let i = AVPlayerItem(asset: a)
        i.startsOnFirstEligibleVariant = true
        i.audioTimePitchAlgorithm = .timeDomain
        if ahead { i.preferredForwardBufferDuration = 4 }  // a pointer passing over a list must not load it all
        let p = AVPlayer()
        p.appliesMediaSelectionCriteriaAutomatically = false
        p.isMuted = ahead
        p.replaceCurrentItem(with: i)
        return Ready(
            id: id, reel: r, louds: list.louds, heights: list.forms.map(\.height), player: p, item: i, lent: lent)
    }
    nonisolated(unsafe) private static var keeps: UInt8 = 0
    /// Seconds read ahead. Left to itself AVPlayer reads some five minutes at once, a video that only waits too, and
    /// YouTube lets a guest have about a hundred pieces in one go: past that it answers 401, for a second or for longer
    /// (measured 2026-12-26). A minute is twenty pieces.
    private static let store = 60.0

    // MARK: open and close

    /// A video opened, in whatever way, is made ready with its first picture and waits to be played (nothing plays by
    /// itself).
    /// `rate`, `track`: as they were when this tab was closed; otherwise the speed of the tab and the recorded sound.
    func open(_ v: Video, at: Double? = nil, rate r: Float? = nil, track t: String? = nil) {
        if video?.id == v.id, fault == nil {
            if let at { seek(at) }
            return
        }
        leave(on: true)
        if lapsed {
            subtitles = true
            lapsed = false
        }
        video = v
        asked = .now
        most = Choice.height
        tries = 0
        lostAt = nil
        bySite = false
        lent = false
        fresh = true
        free = at == nil
        track = t
        picked = t != nil
        if let r { chosen = r }
        rate = min(Shelf.shared.file(v.id) == nil || t != nil ? 2 : 3, pace)
        start(
            at: at
                ?? (remembers()
                    ? Self.unfinished(
                        Places.shared.lately(v.id) ? Places.shared[v.id] : v.from ?? Places.shared[v.id], v) : 0),
            fresh: false, play: false)
        mark(from: at)
    }
    private func start(at: Double, fresh: Bool, play go: Bool) {
        guard let v = video else { return }
        fault = nil
        waiting = soon == nil
        wants = go
        local = nil
        if go, soon == nil { ahead() }
        place.seconds = at  // should it fail before the first picture, the next try begins here too
        work?.cancel()
        work = Task {
            do {
                if bySite {
                    try await page(v.id, at: at)
                    return
                }
                var stream: Ready?
                if Shelf.shared.less(v.id) || track != nil { stream = try? await make(v.id, fresh: fresh) }
                // A dub of a downloaded video, and the guest is shut out: the file has only the recorded sound.
                if stream == nil, track != nil, await YouTube.shared.isShut {
                    bySite = true
                    try await page(v.id, at: at)
                    return
                }
                if stream == nil, let f = Shelf.shared.file(v.id) {
                    try Task.checkCancellation()
                    local = f
                    let i = AVPlayerItem(url: f)
                    i.audioTimePitchAlgorithm = .timeDomain
                    let p = AVPlayer(playerItem: i)
                    p.appliesMediaSelectionCriteriaAutomatically = false
                    take(p, i, at: at)
                    savedWords = Shelf.shared.languages(v.id)
                    if let g = try? await i.asset.loadMediaSelectionGroup(for: .audible), g.options.count > 1 {
                        inFile = g.options.map { o in
                            Track(
                                id: o.extendedLanguageTag ?? "und", name: o.displayName,
                                original: o.displayName.contains("(Original)"))
                        }
                    }
                    words()
                    // The words round it, if the line is there.
                    if let r = try? await YouTube.shared.facts(v.id), video?.id == v.id {
                        reel = r
                        name(r)
                        let t = wanted(r)
                        if t == nil {
                            voice()
                        } else if let t, await inside(t, i) != nil {
                            track = t
                            voice()
                        }
                        level()
                        if wording != nil { cues = [] }
                        words()
                    }
                    return
                }
                let r: Ready
                if let stream {
                    r = stream
                } else if !fresh, let x = ready, x.id == v.id, x.item.status != .failed, x.reel.until > .now {
                    r = x
                } else if !fresh, let m = making, m.id == v.id {
                    // Made ahead it was asked for as a guest alone; opened, an account may be asked too.
                    do { r = try await m.task.value } catch let e as Fault {
                        switch e {
                        case .shut, .refused: r = try await make(v.id, fresh: false)
                        default: throw e
                        }
                    }
                } else {
                    r = try await make(v.id, fresh: fresh)
                }
                guard !Task.isCancelled, video?.id == v.id else { return }
                if ready?.id == v.id { ready = nil }
                if making?.id == v.id { making = nil }
                reel = r.reel
                lent = r.lent
                louds = r.louds
                heights = r.heights
                track = wanted(r.reel)
                name(r.reel)
                r.item.preferredForwardBufferDuration = Self.store
                // A jump asked for while it was being fetched counts.
                take(r.player, r.item, at: r.reel.live ? 0 : place.seconds)
                if track != nil { voice() }
                words()
            } catch is CancellationError {} catch { if !Task.isCancelled, video?.id == v.id { broke(error) } }
        }
    }
    /// From a link comes only the number; the title and the channel come with the video.
    private func name(_ r: Reel) {
        if var v = video {
            v.title = r.video.title
            v.channel = r.video.channel
            v.channelID = r.video.channelID
            video = v
            tell()
        }
    }
    /// As it is called in the preferred language, for the system's panel.
    func call(_ t: String) {
        video?.title = t
        tell()
    }
    private func take(_ p: AVPlayer, _ i: AVPlayerItem, at: Double) {
        if soon != nil {
            soon = nil
            if wants { ahead() }
        }
        drop(standing: turning || small)
        av = p
        item = i
        surface.show(p, over: turning)
        turning = false
        level()
        p.allowsExternalPlayback = false
        watchers = [
            p.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.state() }
            },
            i.observe(\.status, options: [.initial, .new]) { [weak self] i, _ in
                let e = i.error
                let s = i.status
                Task { @MainActor in
                    guard let self, self.item === i else { return }  // another video has been opened meanwhile
                    if s == .failed {
                        self.broke(e, i)
                    } else if s == .readyToPlay {
                        self.tick()
                        if self.seeking, self.target != nil { self.jump() }
                    }
                }
            },
            i.observe(\.presentationSize, options: [.initial, .new]) { [weak self] i, _ in
                let h = Int(i.presentationSize.height)
                // On a pause YouTube's other height may be taken, and for a second there is no size at all; the picture
                // stays (seen 2026-12-26).
                Task { @MainActor in if h > 0, let self, self.item === i { self.height = h } }
            },
        ]
        let c = NotificationCenter.default
        ends = [
            c.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: i, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.finished() }
            },
            c.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: i, queue: .main) {
                [weak self] n in
                let e = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                MainActor.assumeIsolated { if let self { self.broke(e, i) } }
            },
        ]
        ticker = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if at > 1 {
            i.seek(
                to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero,
                completionHandler: nil)
            place.seconds = at
        }
        settle()
        p.defaultRate = rate
        if wants { p.playImmediately(atRate: rate) }
        tell()
    }
    private func page(_ id: String, at: Double) async throws {
        var last = cause ?? Fault.shut  // with nobody to open it for, what the guest was told stays the reason
        for p in under() where Session.read(p) != nil {
            let r: Reel
            do { r = try await YouTube.shared.known(id, p) } catch let e as Fault {
                if case .signedOut = e {
                    last = e
                    continue
                }
                throw e
            }
            guard let jar = await Jar.of(p) else { continue }
            guard !Task.isCancelled, video?.id == id else { throw CancellationError() }
            soon = nil
            drop()
            reel = r
            track = wanted(r)
            name(r)
            unshrink()
            surface.show(nil)  // the page has no small window
            settle()
            let s = Site(
                id, jar: jar, at: r.live ? 0 : place.seconds, play: wants, rate: rate, volume: muted ? 0 : volume,
                track: track ?? r.tracks.first(where: \.original)?.id, live: r.live, most: Choice.height)
            s.told = { [weak self] in self?.hear($0) }
            s.key = { [weak self] in self?.toggle() }
            s.failed = { [weak self, weak s] e in if let self, let s, site === s { broke(e) } }
            site = s
            surface.hold(s.web)
            words()
            return
        }
        throw last
    }
    private var paged = ""  // the sound the page plays, for the checks
    /// YouTube's own advertisement stands in the picture (an account without Premium, on YouTube's own page): the mouse
    /// and the picture are its.
    private(set) var advert = false
    private func hear(_ s: Site.State) {
        if s.advert != advert {
            advert = s.advert
            surface.opened = s.advert
        }
        if s.advert {
            playing = !s.paused
            waiting = false
            if place.line != "" { place.line = "" }
            return
        }
        if s.height > 0 { height = s.height }
        if s.levels != heights { heights = s.levels }
        place.seconds = s.at
        place.from = s.from
        place.length = s.to
        place.loaded = s.loaded
        paged = s.track ?? ""
        playing = !s.paused
        waiting = height == 0 || (wants && s.starved && !s.ended)
        if playing, !waiting { begun() }
        if playing, !waiting, s.at > 0, took == 0 { took = Date.now.timeIntervalSince(asked) }
        if s.ended, !ended { finished() } else { tell() }
        line()
    }
    /// `standing`: the last picture stays until the next player has one (another quality of the same video).
    private func drop(standing: Bool = false) {
        site?.close()
        site = nil
        surface.hold(nil)
        advert = false
        surface.opened = false
        if let ticker { av?.removeTimeObserver(ticker) }
        ticker = nil
        watchers = []
        ends.forEach(NotificationCenter.default.removeObserver)
        ends = []
        av?.pause()
        if !standing {
            av?.replaceCurrentItem(with: nil)
        } else if small, let item {
            item.forwardPlaybackEndTime = item.currentTime()
        }  // its Play finds nothing more to play
        av = nil
        item = nil
        seeking = false
        target = nil
    }
    /// Leaving the video for a list: it stops.
    /// `on`: another video comes at once, and the small window stays for it.
    func leave(on: Bool = false) {
        work?.cancel()
        cueWork?.cancel()
        marking?.cancel()
        if !on { unshrink() }
        keep()
        // Without a picture under it the system shuts its small window at once.
        let held = on && small
        drop(standing: held)
        video = nil
        reel = nil
        local = nil
        cues = []
        fault = nil
        soon = nil
        playing = false
        waiting = false
        wants = false
        ended = false
        height = 0
        took = 0
        track = nil
        louds = [:]
        worded = nil
        picked = false
        inFile = []
        savedWords = []
        heights = []
        gaps = []
        gap = nil
        offers = false
        undoes = nil
        partial = false
        lacking = nil
        turning = false
        place.seconds = 0
        place.length = 0
        place.from = 0
        place.loaded = 0
        place.line = ""
        if !held { surface.show(nil) }
        tell()
    }
    /// Whether a video left goes on from its place the next time: as at YouTube, only for an account whose watch
    /// history is on.
    @ObservationIgnored var remembers: () -> Bool = { false }
    /// How far it was watched, for the covers in the lists.
    @ObservationIgnored var left: ((String, Double, Double) -> Void)?
    @ObservationIgnored private var free = false  // opened with no place asked for
    /// At its very end it was seen to the end, and begins anew.
    private static func unfinished(_ at: Double, _ v: Video) -> Double {
        seconds(v.length).map { at > Double($0) - 5 } == true ? 0 : at
    }
    /// YouTube says it was left there on another device; not once it has been touched here.
    func aim(_ s: Double) {
        // Begun a moment ago and not yet moved by hand counts as untouched: the answer may come after Play.
        guard free, fresh || place.seconds < 10, !live, s > 5, let v = video, !Places.shared.lately(v.id),
            Self.unfinished(s, v) > 0
        else { return }
        // The last stretch before a quit is not told to YouTube, so a place kept here is only left for one a good way
        // off.
        guard abs(place.seconds - s) > (Places.shared[v.id] > 0 ? 60 : 3) else { return }
        place.seconds = s
        if let site {
            site.seek(s)
        } else if av != nil {
            target = s
            if !seeking { jump() }
        }
    }
    func keep() {
        guard let v = video, !live, place.length > 0, remembers() else { return }
        let over = ended || place.seconds > place.length - 5
        let at = over ? 0 : place.seconds
        Places.shared[v.id] = at
        if !fresh, over || at > 5 { left?(v.id, over ? 1 : at / place.length, at) }
    }

    // MARK: what happens by itself

    private func state() {
        guard let av else { return }
        // The small window has a Play and a Pause of its own; at the very end it is not a hand that stops it.
        if small, ended, av.timeControlStatus == .playing {
            ended = false
            wants = true
            ahead()
        }
        if small, !turning, let i = item, i.status == .readyToPlay, !ended {
            if av.timeControlStatus == .paused {
                if !seeking, i.currentTime().seconds < place.length - 1 { wants = false }
            } else if !wants {
                wants = true
                ahead()
            }
        }
        playing = av.timeControlStatus != .paused
        waiting = av.timeControlStatus == .waitingToPlayAtSpecifiedRate
        tell()
    }
    private func tick() {
        guard let av, let item else { return }
        let now = av.currentTime().seconds
        if live {
            if let r = item.seekableTimeRanges.last?.timeRangeValue {
                place.from = r.start.seconds
                place.length = r.end.seconds
            }
        } else if item.duration.isNumeric {
            place.length = item.duration.seconds
        }
        if now.isFinite, !seeking, item.status == .readyToPlay { place.seconds = now }
        place.loaded =
            item.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= now + 1 && $0.end.seconds >= now }?
            .end.seconds ?? now
        if playing, !waiting, height > 0 { begun() }
        if playing, !waiting, now > 0 {
            if took == 0 { took = Date.now.timeIntervalSince(asked) }
            if tries > 0, item.isPlaybackLikelyToKeepUp { tries = 0 }
            if lostAt != nil { lostAt = nil }
        }
        line()
    }
    private func line() {
        let now = place.seconds
        let l = subtitles ? cues.last { $0.from <= now && now < $0.to }?.text ?? "" : ""
        if l != place.line { place.line = l }
        sponsor()
    }
    private func begun() { if fresh { fresh = false } }
    /// At its end it begins again.
    var loops = false
    /// What comes after the end, if anything does.
    @ObservationIgnored var after: (() -> Void)?
    /// The line is there again: what stands round the video may be missing too.
    @ObservationIgnored var restored: (() -> Void)?
    /// To the neighbour in its list, for the keyboard's own keys and the headphones.
    @ObservationIgnored var beside: ((Int) -> Void)?
    @ObservationIgnored var nears: ((Int) -> Bool)?
    private func finished() {
        if loops, wants {
            ended = true
            play()
            return
        }
        let on = wants
        ended = true
        undoes = nil
        wants = false
        playing = false
        keep()
        tell()
        if on { after?() }
    }
    /// The address may have died of age, or the line dropped: three more tries from the same place, then it is said.
    /// `i`: what has failed; one failure may be told in two ways, and counts once.
    private func broke(_ e: Error?, _ i: AVPlayerItem? = nil) {
        if let i {
            guard i === item, i !== failed else { return }
            failed = i
        }
        if let s = e as? Soon, video?.id == s.video.id {
            soon = s
            waiting = false
            playing = false
            tries = 0
            bySite = false
            if var v = video {
                if v.title.isEmpty { v.title = s.video.title }
                v.channel = s.video.channel
                v.channelID = s.video.channelID
                video = v
            }
            tell()
            work = Task {
                try? await Task.sleep(for: .seconds(s.pause))
                guard !Task.isCancelled else { return }
                start(at: 0, fresh: false, play: wants)
            }
            return
        }
        var final = tries >= (bySite ? 1 : 3)  // the page has already waited 25 s by itself
        switch e as? Fault {
        case .refused, .shut, .changed: final = true
        default: break
        }
        guard video != nil, !final else {
            var off =
                (e as NSError?)?.domain == NSURLErrorDomain
                && (e as NSError?)?.code != NSURLErrorUserAuthenticationRequired
            switch e as? Fault {
            case .offline, .slow: off = true
            default: break
            }
            // What has not begun is waited for through a line that drops, too.
            if off, video != nil, let s = soon {
                tries = 0
                work = Task {
                    try? await Task.sleep(for: .seconds(max(15, s.wait)))
                    if !Task.isCancelled { start(at: 0, fresh: false, play: wants) }
                }
                return
            }
            // What a guest is not given, YouTube's own page under a sign-in may still play.
            if video != nil, !off, !bySite, Person.all.contains(where: { Session.read($0) != nil }) {
                bySite = true
                cause = e
                tries = 0
                start(at: place.seconds, fresh: false, play: wants)
                return
            }
            if site != nil { drop() }
            if small, av == nil {
                unshrink()
                surface.show(nil)
            }
            barred =
                switch e as? Fault {
                case .refused, .shut: true
                default: false
                }
            soon = nil
            fault = off ? "No connection." : (e as? Fault)?.localizedDescription ?? "The video stopped."
            waiting = false
            playing = false
            tell()
            // What was playing goes on by itself when the line is there again.
            // For three minutes from the first break: after that nobody waits for the sound, and it would only startle.
            if off, wants {
                let end = lostAt ?? .now + 180
                lostAt = end
                work = Task {
                    guard await lineBack(till: end), fault != nil, wants else { return }
                    tries = 0
                    start(at: place.seconds, fresh: true, play: true)
                    restored?()
                }
            }
            return
        }
        tries += 1
        let pause = Double(tries)
        waiting = true
        work = Task {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            start(at: place.seconds, fresh: true, play: wants)  // as it was left: a pause and a jump meanwhile count
        }
    }
    func again() {
        tries = 0
        lostAt = nil
        bySite = false
        asked = .now
        start(at: place.seconds, fresh: true, play: wants)
    }

    // MARK: sponsors

    private(set) var gap: Gap?  // the one it is in now
    private(set) var offers = false  // the button to skip it stands by itself, for the first seconds of it
    private(set) var gaps: [Gap] = []
    @ObservationIgnored private var marking: Task<Void, Never>?
    @ObservationIgnored private var spared: Set<Gap> = []  // gone into by hand, or come back to: not skipped by itself
    @ObservationIgnored private var since = 0.0
    /// A sponsor was skipped from this moment; whoever keeps the undo hears of it.
    @ObservationIgnored var passed: ((Double) -> Void)?
    func mark(from at: Double? = nil) {
        marking?.cancel()
        gaps = []
        gap = nil
        offers = false
        spared = []
        guard Choice.sponsors != .off, let id = video?.id else { return }
        marking = Task {
            let g = await YouTube.gaps(id)
            if !Task.isCancelled, video?.id == id {
                gaps = g
                if let at { spare(at) }
                sponsor()
            }
        }
    }
    private func spare(_ to: Double) {
        if let g = gaps.first(where: { $0.from <= to && to < $0.to }) { spared.insert(g) }
    }
    private func sponsor() {
        // Half a second from its end there is nothing left to skip.
        let now = place.seconds
        let g = live ? nil : gaps.first { $0.from <= now && now < $0.to - 0.5 }
        if g != gap {
            gap = g
            since = now
        }
        if let g, Choice.sponsors == .itself, playing, !waiting, !seeking, !spared.contains(g) {
            pass()
            undoes = (at: g.from, to: g.to)
            return
        }
        if let u = undoes, now > u.to + 6 * Double(max(1, rate)) { undoes = nil }
        let o = g != nil && now >= since && now - since < 8 * Double(max(1, rate))
        if o != offers { offers = o }
    }
    /// One was just skipped by itself: for some seconds a press leads back, and it is seen why the video leapt.
    private(set) var undoes: (at: Double, to: Double)?
    func back() {
        if let u = undoes {
            undoes = nil
            seek(u.at)
        }
    }
    /// Over the sponsor to where the author goes on.
    func pass() {
        guard let g = gap else { return }
        let from = place.seconds
        gap = nil
        offers = false
        seek(g.to)
        passed?(from)
    }

    // MARK: the height of the picture

    /// The height of the downloaded file that plays; nil: it is a stream.
    var filed: Int? { local == nil ? nil : height }
    private(set) var heights: [Int] = []  // those this video is played in, the best first
    @ObservationIgnored private var turning = false
    /// What was asked for when this one was opened: another tab may have chosen since.
    private(set) var most = Choice.height
    func limit(_ h: Int) {
        Choice.height = h
        guard h != most else { return }
        most = h
        ready = nil
        making?.task.cancel()
        making = nil
        if let site {
            site.limit(h)
            return
        }
        guard video != nil, local == nil, fault == nil else { return }
        // The small window holds to the layer it has.
        turning = height > 0 && !small
        start(at: place.seconds, fresh: false, play: wants)
    }

    // MARK: the small window over the others, the system's own

    private(set) var small = false
    /// Its button that leads back.
    @ObservationIgnored var home: (() -> Void)?
    @ObservationIgnored private var shrinker: Shrinker?
    /// YouTube's own page has none: WebKit gives it to Safari alone.
    var shrinks: Bool { av != nil && height > 0 && AVPictureInPictureController.isPictureInPictureSupported() }
    func shrink() {
        if small {
            unshrink()
            return
        }
        guard shrinks else { return }
        shrinker = Shrinker(
            surface.picture, began: { [weak self] in self?.small = true },
            ended: { [weak self] in
                self?.small = false
                self?.shrinker = nil
            }, back: { [weak self] in self?.home?() })
    }
    private func unshrink() { shrinker?.stop() }

    // MARK: what is done by hand

    func play() {
        if soon != nil {
            wants = true
            return
        }
        wants = true
        ahead()
        if fault != nil {
            again()
            return
        }
        if ended {
            ended = false
            seek(0, byHand: false)
        }
        site?.play()
        av?.playImmediately(atRate: rate)
    }
    func pause() {
        wants = false
        if soon != nil { return }
        site?.pause()
        av?.pause()
        keep()
    }
    /// Stopped by something else than a hand (the Mac slept): one press goes on.
    private var stopped: Bool { av?.timeControlStatus == .paused && item?.status == .readyToPlay }
    func toggle() {
        guard video != nil else { return }
        if fault != nil {
            wants = true
            again()
        } else if wants && !ended && !stopped {
            pause()
        } else {
            play()
        }
    }
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var target: Double?
    /// Asked while another jump is on, only the last one counts.
    /// `byHand`: to a place pointed at; a sponsor there is not skipped by itself.
    func seek(_ s: Double, byHand: Bool = true) {
        guard video != nil, !(live && place.length == 0) else { return }
        ended = false
        begun()
        if byHand { free = false }
        // Until the length is known there is no end to stop at.
        let to = max(place.from, place.length > 0 ? min(s, max(place.from, place.length - (live ? 0 : 0.5))) : s)
        place.seconds = to
        if byHand { spare(to) }
        if let u = undoes, abs(to - u.to) > 0.5 { undoes = nil }
        if let site {
            site.seek(to)
            return
        }
        target = to
        if av != nil, !seeking { jump() }
    }
    private func jump() {
        guard let av, let item, let to = target else {
            seeking = false
            return
        }
        // Before the video is ready a jump is thrown away; it stays the aim until then.
        guard item.status == .readyToPlay else {
            seeking = true
            return
        }
        seeking = true
        target = nil
        av.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self, weak av] _ in
            Task { @MainActor in
                guard let self, let av, self.av === av else { return }
                self.jump()
                if !self.seeking { self.tell() }
            }
        }
    }
    func skip(_ s: Double) { seek(place.seconds + s, byHand: s < 0) }
    /// One picture on or back, standing still.
    func frame(_ n: Int) {
        guard let item, !live else { return }
        if wants { pause() }
        begun()
        item.step(byCount: n)
        place.seconds = item.currentTime().seconds
    }
    /// A tenth of the video by its number.
    func tenth(_ n: Int) {
        if !live, place.length > 0 {
            seek(place.length * Double(n) / 10)
            if !playing { called += 1 }
        }
    }
    func faster(_ d: Float) { speed(min(fastest, max(Self.slowest, ((rate + d) * 100).rounded() / 100))) }
    static let slowest: Float = 0.25
    /// Over 2× AVPlayer with a picture begins a stream anew some fifteen times a second, H.264 and VP9 alike, and
    /// YouTube shuts it out (measured 2026-12-26);
    /// from a file it plays as it should.
    var fastest: Float { local == nil ? 2 : 3 }
    func speed(_ r: Float) {
        if r > fastest {
            Word.shared.say("\(Self.name(r)) plays only from a download.")
            return
        }
        chosen = r
        rate = r
        site?.rate(r)
        av?.defaultRate = r
        if wants, !ended { av?.rate = r }
        tell()
    }
    /// By its key a speed turns on and, pressed again, back to the usual one.
    func turn(_ r: Float) { speed(rate == r ? Choice.speed : r) }
    /// The speed of the tab, as far as this video goes. A stream that is on begins at 1×: it has nothing ahead to hurry
    /// to.
    private func settle() { if !live { rate = min(fastest, pace) } else if fresh { rate = 1 } }
    nonisolated static func name(_ r: Float) -> String {
        r.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US"))) + "×"
    }
    /// At nought it is as good as muted.
    func hush() { if volume == 0 { loud(0.5) } else { muted.toggle() } }
    func louder(_ d: Float) { loud(((volume + d) * 100).rounded() / 100) }
    func loud(_ v: Float) {
        volume = min(1, max(0, v))
        settings.set(volume, forKey: "volume")
        muted = false
    }
    private func level() {
        site?.volume(muted ? 0 : volume)
        av?.isMuted = muted
        av?.volume = volume * (track.flatMap { louds[$0] }.map(YouTube.gain) ?? reel?.gain ?? 1)
    }
    /// The sound of a downloaded file in the language of this one (empty: the recorded sound); nil: the file has none
    /// such.
    private func inside(_ id: String, _ i: AVPlayerItem) async -> AVMediaSelectionOption? {
        guard let g = try? await i.asset.loadMediaSelectionGroup(for: .audible) else { return nil }
        let want = id.isEmpty ? tracks.first(where: \.original)?.id ?? "" : id
        let l = Tongue.base(want.split(separator: ".").first.map(String.init) ?? "")
        return g.options.first { Tongue.base($0.extendedLanguageTag ?? "") == l }
    }
    /// Another of the video's sounds, from the same place on. A downloaded file has the recorded one and the dubs in
    /// the preferred languages; for another the stream is played.
    func hear(_ t: Track) {
        let id = t.original ? nil : t.id
        guard id != track, video != nil else { return }
        track = id
        picked = true
        guard local != nil, let item else {
            voice()
            return
        }
        Task {
            if await inside(id ?? "", item) != nil {
                voice()
            } else if track == id {
                start(at: place.seconds, fresh: false, play: wants)
            }
        }
    }
    private func voice() {
        guard let id = track ?? tracks.first(where: \.original)?.id else { return }
        if let site {
            site.track(id)
            return
        }
        guard let item else { return }
        if local != nil {
            Task {
                if let o = await inside(track ?? "", item),
                    let g = try? await item.asset.loadMediaSelectionGroup(for: .audible), self.item === item
                {
                    item.select(o, in: g)
                    level()
                }
            }
            return
        }
        Task {
            guard let g = try? await item.asset.loadMediaSelectionGroup(for: .audible), self.item === item,
                id == track ?? tracks.first(where: \.original)?.id
            else { return }
            for o in g.options {
                if let m = AVMetadataItem.metadataItems(
                    from: o.commonMetadata, filteredByIdentifier: .commonIdentifierTitle
                ).first, (try? await m.load(.stringValue)) == id, self.item === item {
                    item.select(o, in: g)
                    level()
                    return
                }
            }
        }
    }
    /// What is really heard, for the checks.
    func heard() async -> String? {
        if site != nil { return paged }
        guard let item, let g = try? await item.asset.loadMediaSelectionGroup(for: .audible),
            let o = item.currentMediaSelection.selectedMediaOption(in: g),
            let m = AVMetadataItem.metadataItems(from: o.commonMetadata, filteredByIdentifier: .commonIdentifierTitle)
                .first
        else { return nil }
        return try? await m.load(.stringValue)
    }
    private func words() {
        cueWork?.cancel()
        if partial {
            cues = []
            partial = false
        }
        line()
        learn()
        guard subtitles, cues.isEmpty, let id = video?.id else { return }
        // Those on the disk first: they are there without a connection too.
        if local != nil, worded == nil,
            let l = wording.flatMap({ w in savedWords.first { Tongue.base($0) == Tongue.base(w) } })
                ?? (wording.flatMap(written) == nil ? savedWords.first : nil), case let c = Shelf.shared.cues(id, l),
            !c.isEmpty
        {
            if let to = foreign(l) {
                cueWork = Task { await translate(c, l, to, id) }
            } else {
                cues = c
                line()
            }
            return
        }
        guard let said = reel?.caption else { return }
        let c = worded ?? wording.flatMap(written) ?? said
        cueWork = Task {
            do {
                let l = try await YouTube.shared.cues(c)
                guard !Task.isCancelled, video?.id == id else { return }
                if let to = foreign(c.lang) {
                    await translate(l, c.lang, to, id)
                } else {
                    cues = l
                    line()
                }
            } catch {
                if !Task.isCancelled, video?.id == id {
                    lapsed = true
                    subtitles = false
                    Word.shared.say((error as? Fault)?.localizedDescription ?? "No connection.")
                }
            }
        }
    }
    /// The words there are, are in another language than the preferred ones: which one they are to be put into.
    private func foreign(_ have: String) -> String? {
        worded == nil
            ? wording.flatMap { Tongue.base($0) == Tongue.base(have) || !Choice.languages.contains($0) ? nil : $0 }
            : nil
    }
    /// Of the preferred languages, those the Mac can put this video's words into.
    private(set) var able: Set<String> = []
    @ObservationIgnored private var learnt = ""
    func learn() {
        guard let from = reel?.caption?.lang ?? savedWords.first else { return }
        let key = from + ">" + Choice.languages.joined(separator: " ")
        guard key != learnt else { return }
        learnt = key
        Task {
            var out: Set<String> = []
            for l in Choice.languages where Tongue.base(l) != Tongue.base(from) {
                if await Interpreter.knows(from, l) != nil { out.insert(l) }
            }
            if learnt == key { able = out }
        }
    }
    // what is translated of this video: switched off and on, it goes on from there
    @ObservationIgnored private var put: (key: String, lines: [Int: [Cue]]) = ("", [:])
    @ObservationIgnored private var partial = false  // the words are being translated: those that are there are not all
    /// The Mac has yet to fetch these languages: a view asks for it, since the system's question needs a window
    /// (watch.swift).
    private(set) var lacking: TranslationSession.Configuration?
    private func translate(_ l: [Cue], _ from: String, _ to: String, _ id: String) async {
        // Not a language it knows, or not fetched: the words as they were spoken.
        let known = await Interpreter.knows(from, to)
        guard !Task.isCancelled, video?.id == id else { return }
        guard known == true else {
            cues = l
            line()
            if known == false, Self.declined.insert(from + ">" + to).inserted {
                lacking = .init(source: Interpreter.tongue(from), target: Interpreter.tongue(to))
            }
            return
        }
        partial = true
        let key = [id, from, to].joined(separator: " ")
        if put.key != key { put = (key, [:]) }
        do {
            try await Interpreter.translate(l, from, to, had: put.lines, now: { place.seconds }) { d in
                if !Task.isCancelled, video?.id == id {
                    put = (key, d)
                    cues = d.values.joined().sorted { $0.from < $1.from }
                    line()
                }
            }
            if !Task.isCancelled { partial = false }
        } catch {
            if !Task.isCancelled, video?.id == id {
                partial = false
                cues = l
                line()
            }
        }
    }
    /// Pairs the system has asked about: not again until the next launch, in any tab, or until the language is chosen
    /// anew.
    @ObservationIgnored private static var declined: Set<String> = []
    /// The system's question is answered. Its Done says nothing of what was pressed before it: the languages may be on
    /// their way still, so they are waited for, ten minutes, whatever is done with the video meanwhile; the words stand
    /// as they were spoken until then.
    func fetched() {
        guard let c = lacking, let from = c.source, let to = c.target else {
            lacking = nil
            return
        }
        lacking = nil
        Task { [weak self] in
            for _ in 0..<300 {
                if await Interpreter.has(from, to) {
                    guard let self else { return }
                    if subtitles, worded == nil {
                        cues = []
                        words()
                    }
                    return
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    var hasSubtitles: Bool { reel?.caption != nil || !cues.isEmpty || !savedWords.isEmpty }

    // MARK: the keyboard's own play key and the system's panel

    static func listen() {
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { _ in
            MainActor.assumeIsolated { front?.toggle() }
            return .success
        }
        c.playCommand.addTarget { _ in
            MainActor.assumeIsolated { front?.play() }
            return .success
        }
        c.pauseCommand.addTarget { _ in
            MainActor.assumeIsolated { front?.pause() }
            return .success
        }
        c.nextTrackCommand.addTarget { _ in
            MainActor.assumeIsolated { front?.beside?(1) }
            return .success
        }
        c.previousTrackCommand.addTarget { _ in
            MainActor.assumeIsolated { front?.beside?(-1) }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { e in
            let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            MainActor.assumeIsolated { front?.seek(t) }
            return .success
        }
    }
    private func tell() {
        guard Self.front === self else { return }
        let c = MPNowPlayingInfoCenter.default()
        let keys = MPRemoteCommandCenter.shared()
        keys.nextTrackCommand.isEnabled = nears?(1) == true
        keys.previousTrackCommand.isEnabled = nears?(-1) == true
        guard let v = video else {
            c.nowPlayingInfo = nil
            c.playbackState = .stopped
            return
        }
        c.nowPlayingInfo = [
            MPMediaItemPropertyTitle: v.title, MPMediaItemPropertyArtist: v.channel,
            MPMediaItemPropertyPlaybackDuration: place.length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: place.seconds,
            MPNowPlayingInfoPropertyPlaybackRate: playing && !ended ? Double(rate) : 0,
            MPNowPlayingInfoPropertyIsLiveStream: live,
        ]
        c.playbackState = playing && !ended ? .playing : .paused
    }
}

/// What was going on at a moment, for the timeline: from the file, if the video is downloaded, else from YouTube's
/// sheets.
@MainActor final class Scenes {
    private var id = "", sheets: [Int: Task<CGImage?, Never>] = [:], ahead: Task<Void, Never>?
    private var file: (url: URL, maker: AVAssetImageGenerator)?
    /// The moments one picture stands for have one number: within it nothing is asked for again.
    func number(_ t: Double, _ v: Video?, _ b: Board?) -> Int? {
        guard let v else { return nil }
        return Shelf.shared.file(v.id) != nil ? Int(t) : b?.number(at: t)
    }
    func picture(_ t: Double, _ v: Video, _ b: Board?) async -> CGImage? {
        if id != v.id {
            id = v.id
            sheets.values.forEach { $0.cancel() }
            sheets = [:]
            ahead?.cancel()
            ahead = nil
            file = nil
        }
        if let u = Shelf.shared.file(v.id) {
            if file?.url != u {
                let m = AVAssetImageGenerator(asset: AVURLAsset(url: u))
                m.maximumSize = CGSize(width: 640, height: 640)
                m.appliesPreferredTrackTransform = true
                m.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
                m.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
                file = (u, m)
            }
            guard let maker = file?.maker else { return nil }
            return await withCheckedContinuation { c in
                maker.generateCGImageAsynchronously(for: CMTime(seconds: t, preferredTimescale: 600)) { i, _, _ in
                    c.resume(returning: i)
                }
            }
        }
        guard let b else { return nil }
        let n = b.number(at: t)
        let i = await sheet(b.sheet(n), b)
        // The sheets beside it come next; of a video of ordinary length all of them, a few hundred kilobytes.
        if ahead == nil, i != nil {
            ahead = Task {
                for k in 0..<b.sheets where b.sheets <= 12 || abs(k - b.sheet(n)) < 3 {
                    if Task.isCancelled { return }
                    _ = await sheet(k, b)
                }
            }
        }
        return i?.cropping(to: b.place(n))
    }
    private func sheet(_ k: Int, _ b: Board) async -> CGImage? {
        if let s = sheets[k] { return await s.value }
        let s = Task { () -> CGImage? in
            guard let u = b.address(k), let (d, r) = try? await bareNet.data(from: u),
                (r as? HTTPURLResponse)?.statusCode == 200, let src = CGImageSourceCreateWithData(d as CFData, nil)
            else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        sheets[k] = s
        let i = await s.value
        if i == nil { sheets[k] = nil }
        return i
    }
}

/// Where each video was left: the last two hundred unfinished ones, on this Mac only.
@MainActor final class Places {
    static let shared = Places()
    private struct One: Codable { var id: String, at: Double }
    private let file = Session.folder.appending(path: "places.json")
    private var all: [One]
    func clear() {
        all = []
        try? FileManager.default.removeItem(at: file)
    }
    private init() { all = Disk.read([One].self, file) ?? [] }
    /// Left here a few minutes ago: YouTube and a list read before may not know it yet.
    func lately(_ id: String) -> Bool { stamps[id].map { $0 > .now - 600 } ?? false }
    private var stamps: [String: Date] = [:]
    subscript(id: String) -> Double {
        get { all.first { $0.id == id }?.at ?? 0 }
        set {
            stamps[id] = .now
            all.removeAll { $0.id == id }
            if newValue > 5 { all.insert(One(id: id, at: newValue), at: 0) }
            Disk.write(Array(all.prefix(200)), file)
        }
    }
}

/// The picture itself.
final class Surface: NSView {
    private(set) var picture = AVPlayerLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer!.backgroundColor = .black
        picture.videoGravity = .resizeAspect
        layer!.addSublayer(picture)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        old?.frame = bounds
        CATransaction.commit()
    }
    private weak var page: NSView?
    func hold(_ v: NSView?) {
        page?.removeFromSuperview()
        page = v
        if let v {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
    }
    /// The page is only looked at: the mouse belongs to the app's own controls.
    override func hitTest(_ p: NSPoint) -> NSView? {
        let v = super.hitTest(p)
        return v == nil || opened ? v : self
    }
    /// But an advertisement has things of its own to press.
    var opened = false
    private var old: AVPlayerLayer?, sees: NSKeyValueObservation?
    /// `over`: the picture that is there stays until the new player has drawn its own, so that nothing goes black
    /// between the two.
    func show(_ p: AVPlayer?, over: Bool = false) {
        clear()
        guard over, let p else {
            picture.player = p
            return
        }
        let n = AVPlayerLayer()
        n.videoGravity = .resizeAspect
        n.frame = bounds
        n.player = p
        old = picture
        picture = n
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer!.insertSublayer(n, below: old)
        CATransaction.commit()
        sees = n.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] l, _ in
            if l.isReadyForDisplay { Task { @MainActor in self?.clear() } }
        }
    }
    private func clear() {
        sees = nil
        guard let o = old else { return }
        old = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        o.removeFromSuperlayer()
        CATransaction.commit()
        o.player?.replaceCurrentItem(with: nil)
        o.player = nil
    }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// One stay of the picture in the system's small window.
@MainActor final class Shrinker: NSObject, @preconcurrency AVPictureInPictureControllerDelegate {
    private let c: AVPictureInPictureController?, began: () -> Void, ended: () -> Void, back: () -> Void
    private var waits: NSKeyValueObservation?, over = false
    init(_ l: AVPlayerLayer, began: @escaping () -> Void, ended: @escaping () -> Void, back: @escaping () -> Void) {
        c = AVPictureInPictureController(playerLayer: l)
        self.began = began
        self.ended = ended
        self.back = back
        super.init()
        c?.delegate = self
        // Only some moments after it is made does it say that it can.
        waits = c?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            if c.isPictureInPicturePossible {
                Task { @MainActor in
                    guard let self, self.waits != nil else { return }
                    self.waits = nil
                    self.c?.startPictureInPicture()
                }
            }
        }
        if c == nil { end() }
    }
    func stop() {
        waits = nil
        if c?.isPictureInPictureActive == true { c?.stopPictureInPicture() } else { end() }
    }
    private func end() {
        if !over {
            over = true
            ended()
        }
    }
    func pictureInPictureControllerDidStartPictureInPicture(_: AVPictureInPictureController) { began() }
    func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) { end() }
    func pictureInPictureController(
        _: AVPictureInPictureController, failedToStartPictureInPictureWithError _: any Error
    ) { end() }
    func pictureInPictureController(
        _: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        back()
        done(true)
    }
}
