import AVFoundation
import CryptoKit
import SwiftUI
import VideoToolbox

/// What of a video is asked for. The whole film is what the button brings; the rest is chosen in the window «Download».
struct Want: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case film, sound, words, cover }
    var kind = Kind.film
    var most: Int?  // the film's height is not to go over it; nil: as the settings say
    var from: Double?, to: Double?, name: String?  // a part of it, and what it is called, if it is a chapter
    var folder: String?, number: Int?  // of a playlist: its own folder, and the place in it
    var lang: String?  // of saved subtitles: which
    var whole: Bool { kind == .film && from == nil }
    /// One video may lie on the disk whole, as a sound and in parts: each under a name of its own. The whole film has
    /// the video's.
    func key(_ id: String) -> String {
        whole && folder == nil
            ? id
            : [id, kind.rawValue, from.map { "\(Int($0 * 10))-\(Int((to ?? 0) * 10))" }, lang, folder].compactMap(
                \.self
            ).joined(separator: " ")
    }
}
/// `less`: YouTube has it higher than this Mac opens it from a file, so with a connection the stream is played.
struct Saved: Codable, Hashable, Identifiable, Sendable {
    var video: Video, file: String, less: Bool? = nil, want: Want? = nil, height: Int? = nil, size: Int? = nil
    var sounds: [String]? = nil, words: [String]? = nil  // the languages that lie in the file, read out of it once
    var id: String { want?.key(video.id) ?? video.id }
    var film: Bool { (want ?? Want()).whole }
    /// «2160p  287 MB», «Audio  6 MB», «1:20 – 3:40  1080p  31 MB».
    var facts: String {
        let w = want ?? Want()
        let part = w.name ?? w.from.map { clock(Int($0)) + " – " + clock(Int(w.to ?? 0)) }
        return [
            part,
            w.kind == .film
                ? height.map { "\($0)p" }
                : w.kind == .sound
                    ? "Audio" : w.kind == .words ? "Subtitles" + (w.lang.map { " " + Tongue.name($0) } ?? "") : "Cover",
            size.map(Self.amount), w.folder,
        ].compactMap(\.self).joined(separator: "  ")
    }
    static func amount(_ n: Int) -> String {
        ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: Locale(identifier: "en_US")).format(Int64(n))
    }
}

/// Everything kept on the disk: only what is asked for by hand.
@MainActor @Observable final class Shelf {
    static let shared = Shelf()
    nonisolated static let usual =
        ProcessInfo.processInfo.environment["VIDIMUS_HOME"].map { URL(filePath: $0).appending(path: "Movies") }
        ?? URL.moviesDirectory.appending(path: "Vidimus")
    nonisolated static var folder: URL { Choice.folder.map { URL(filePath: $0) } ?? usual }
    private static let index = Session.folder.appending(path: "downloads.json"),
        line = Session.folder.appending(path: "downloading.json")

    private(set) var saved: [Saved] = []
    /// What is on its way, the last asked for first; kept on the disk, so that the next launch goes on with it.
    struct Coming: Codable, Hashable, Identifiable, Sendable {
        var video: Video, want: Want
        var id: String { want.key(video.id) }
    }
    private(set) var coming: [Coming] = []
    struct Pace: Hashable { var part = 0.0, have = 0, all = 0, fault: String? = nil }
    private(set) var under: [String: Pace] = [:]
    private var resting: Task<Void, Never>?
    private var works: [String: Task<Void, Never>] = [:]
    var told: ((String) -> Void)?

    private init() {
        saved = Disk.read([Saved].self, Self.index) ?? []
        look()
        if !saved.isEmpty { sweepWords() }  // empty: there are none, or the index could not be read
        if let l = Disk.read([Coming].self, Self.line) {
            coming = l.filter { x in !saved.contains { $0.id == x.id } }
            for c in coming { under[c.id] = Pace() }
        }
    }
    /// The key under which a film is on its way, into whatever folder, or whatever else has this one.
    func way(_ id: String) -> String? {
        under[id] != nil ? id : coming.first { $0.want.whole && $0.video.id == id }?.id
    }
    func state(_ id: String) -> Keeping {
        if let p = way(id).flatMap({ under[$0] }) {
            p.fault.map(Keeping.stopped) ?? .on(p.part)
        } else {
            file(id) == nil ? .no : .yes
        }
    }
    /// A file taken away in Finder is no longer a download; one on a disk that is not connected is, and comes back with
    /// it.
    func look() {
        let fm = FileManager.default
        var gone: Set<String> = []
        var far: Set<String> = []
        for s in saved where !fm.fileExists(atPath: url(s).path) {
            let p = url(s).pathComponents
            if p.count > 3, p[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/" + p[2]) {
                far.insert(s.id)
            } else {
                gone.insert(s.id)
            }
        }
        if far != away { away = far }
        if !gone.isEmpty {
            saved.removeAll { gone.contains($0.id) }
            write()
        }
    }
    private var away: Set<String> = []
    /// It lies on a disk that is not connected now.
    func far(_ k: String) -> Bool {
        away.contains(k) || saved.contains { $0.video.id == k && $0.film && away.contains($0.id) }
    }
    private func write() { Disk.write(saved, Self.index) }
    private func keep() { Disk.write(coming, Self.line) }
    /// A path of its own is told whole: the folder may be changed later, and what lies in the old one stays there.
    func url(_ s: Saved) -> URL { s.file.hasPrefix("/") ? URL(filePath: s.file) : Self.usual.appending(path: s.file) }
    /// The whole film of a video, wherever it lies, or whatever else has this key.
    func one(_ id: String) -> Saved? {
        (saved.first { $0.id == id } ?? saved.first { $0.film && $0.video.id == id }).flatMap {
            away.contains($0.id) ? nil : $0
        }
    }
    func less(_ id: String) -> Bool { one(id)?.less == true }
    func file(_ id: String) -> URL? { one(id).map(url) }

    /// The button at what is on its way: stop, or go on after a fault.
    func toggle(_ v: Video) {
        if let k = way(v.id) { if under[k]?.fault == nil { cancel(k) } else { again(k) } } else { want([v]) }
    }
    func want(_ l: [Video], _ w: Want = Want()) {
        for (n, v) in l.enumerated().reversed() where !v.live {
            // What was watched of it changes from day to day and is no part of a file.
            var v = v
            v.seen = nil
            v.from = nil
            var w = w
            if w.folder != nil { w.number = n + 1 }
            let k = w.key(v.id)
            // What stopped by a fault gives way to what is asked for now. The whole film in another quality takes the
            // place of the one that is here;
            // anything else that is here already is only shown.
            if under[k]?.fault != nil { drop(k) }
            guard under[k] == nil else { continue }
            if let there = saved.first(where: { $0.id == k }), !away.contains(k), w.most == nil {
                if l.count == 1 { NSWorkspace.shared.activateFileViewerSelecting([url(there)]) }
                continue
            }
            under[k] = Pace()
            coming.insert(Coming(video: v, want: w), at: 0)
        }
        keep()
        go()
    }
    func cancel(_ k: String) {
        works[k]?.cancel()
        drop(k)
    }
    func again(_ k: String) {
        under[k] = Pace()
        go()
    }
    private func drop(_ k: String) {
        under[k] = nil
        coming.removeAll { $0.id == k }
        try? FileManager.default.removeItem(at: Self.half(k))
        keep()
    }
    /// Two at a time, the first asked for first.
    func go() {
        learn()
        for c in coming.reversed() where works.count < 2 && works[c.id] == nil && under[c.id]?.fault == nil {
            download(c)
        }
    }
    /// The line dropped: in half a minute it goes on by itself, so the ring stays.
    private func rest() {
        guard resting == nil else { return }
        resting = Task {
            try? await Task.sleep(for: .seconds(30))
            resting = nil
            go()
        }
    }
    /// The new copy was made while the old one lay there, so it is called «… 2»: the old one gone, it takes its name.
    private static func named(_ new: String, as old: String) -> String {
        func at(_ f: String) -> URL { f.hasPrefix("/") ? URL(filePath: f) : usual.appending(path: f) }
        let n = at(new)
        let o = at(old)
        let base = o.deletingPathExtension().lastPathComponent
        guard n.deletingLastPathComponent() == o.deletingLastPathComponent(), n.pathExtension == o.pathExtension,
            n.lastPathComponent.hasPrefix(base + " "),
            Int(n.deletingPathExtension().lastPathComponent.dropFirst(base.count + 1)) != nil,
            !FileManager.default.fileExists(atPath: o.path), (try? FileManager.default.moveItem(at: n, to: o)) != nil
        else { return new }
        return old
    }
    /// All of it together.
    var weight: String {
        let n = saved.compactMap(\.size).reduce(0, +)
        return n == 0 ? "" : Saved.amount(n)
    }
    /// What a film has in it is read from the film itself, so that those of before are told as well.
    @ObservationIgnored private var reading: Task<Void, Never>?
    private func learn() {
        func unread(_ s: Saved) -> Bool {
            s.sounds == nil && !away.contains(s.id) && [.film, .sound].contains((s.want ?? Want()).kind)
        }
        guard reading == nil, saved.contains(where: unread) else { return }
        reading = Task {
            defer { reading = nil }
            for s in saved where unread(s) {
                let a = AVURLAsset(url: url(s))
                func tongues(_ c: AVMediaCharacteristic) async -> [String] {
                    guard let g = try? await a.loadMediaSelectionGroup(for: c) else { return [] }
                    return g.options.compactMap { $0.extendedLanguageTag.map(Tongue.base) }.filter { $0 != "und" }
                        .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
                }
                // With one sound alone there is no group to choose from; the track itself tells its language.
                var h = await tongues(.audible)
                if h.isEmpty, let t = try? await a.loadTracks(withMediaType: .audio).first {
                    var l = try? await t.load(.extendedLanguageTag)
                    if l == nil { l = try? await t.load(.languageCode) }
                    if let l, l != "und" { h = [Tongue.base(l)] }
                }
                let w = await tongues(.legible)
                if let i = saved.firstIndex(where: { $0.id == s.id && $0.file == s.file }) {
                    saved[i].sounds = h
                    saved[i].words = w
                }
            }
            write()
        }
    }
    /// Where the bytes of a download lie until it is whole: after a broken line or a quit it goes on from them.
    nonisolated static func half(_ k: String) -> URL {
        let name = SHA256.hash(data: Data(k.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return Session.folder.appending(path: "Downloading/" + name)
    }
    /// Such bytes of what is no more on its way.
    static func sweep() {
        let here = Set(shared.coming.map { half($0.id).lastPathComponent })
        let all = half("").deletingLastPathComponent()
        for u in (try? FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: nil)) ?? []
        where !here.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
    }
    /// Into the Trash, and Undo brings it back.
    func remove(_ id: String, _ undo: UndoManager) {
        // What cannot be reached is only taken off the list.
        if far(id), one(id) == nil, let i = saved.firstIndex(where: { $0.id == id || ($0.film && $0.video.id == id) }) {
            let s = saved.remove(at: i)
            write()
            undo.registerUndo(withTarget: self) { t in
                MainActor.assumeIsolated {
                    t.saved.insert(s, at: min(i, t.saved.count))
                    t.look()
                    t.write()
                }
            }
            undo.setActionName("Remove from List")
            return
        }
        guard let k = one(id)?.id, let i = saved.firstIndex(where: { $0.id == k }) else { return }
        let s = saved[i]
        let u = url(s)
        var there: NSURL?
        do { try FileManager.default.trashItem(at: u, resultingItemURL: &there) } catch {
            told?(error.localizedDescription)
            return
        }
        saved.remove(at: i)
        write()
        guard let bin = there as URL? else { return }
        undo.registerUndo(withTarget: self) { t in
            MainActor.assumeIsolated {
                do { try FileManager.default.moveItem(at: bin, to: u) } catch {
                    t.told?(error.localizedDescription)
                    return
                }
                t.saved.insert(s, at: min(i, t.saved.count))
                t.write()
                undo.registerUndo(withTarget: t) { t in MainActor.assumeIsolated { t.remove(id, undo) } }
                undo.setActionName("Move to Trash")
            }
        }
        undo.setActionName("Move to Trash")
    }
    /// The words of a saved video lie beside its line in the index, for the time without a connection.
    nonisolated static func words(_ id: String) -> URL { Session.folder.appending(path: "words/\(id).json") }
    /// The words of films that are here no more; not at their removal, for Undo brings a film back.
    private func sweepWords() {
        let here = Set(saved.map { Self.words($0.video.id).lastPathComponent })
        let folder = Self.words("").deletingLastPathComponent()
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where !here.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
    }
    /// Each language, the spoken one first.
    struct Said: Codable, Sendable { var lang: String, cues: [Cue] }
    private func said(_ id: String) -> [Said] {
        guard let d = try? Data(contentsOf: Self.words(id)) else { return [] }
        return (try? JSONDecoder().decode([Said].self, from: d)) ?? (try? JSONDecoder().decode([Cue].self, from: d)).map
        { [Said(lang: "und", cues: $0)] } ?? []
    }
    func languages(_ id: String) -> [String] { said(id).map(\.lang) }
    func cues(_ id: String, _ l: String) -> [Cue] { said(id).first { $0.lang == l }?.cues ?? [] }

    private func download(_ c: Coming) {
        // The Mac does not fall asleep over a download.
        let awake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Downloading a video")
        let k = c.id
        works[k] = Task {
            var on = true
            do {
                // Of a playlist, and it is here already, asked for in the same quality: a second copy, which takes no
                // room, and no second fetching.
                let here =
                    c.want.folder != nil && c.want.whole
                    ? saved.first {
                        $0.film && $0.video.id == c.video.id && $0.want?.most == c.want.most && !away.contains($0.id)
                    }.map { ($0, url($0)) } : nil
                let made = try await Fetch(c).run(here) { have, all in
                    Task { @MainActor in
                        if self.under[k] != nil {
                            self.under[k] = Pace(
                                part: all > 0 ? min(1, Double(have) / Double(all)) : 0, have: have, all: all)
                        }
                    }
                }
                try Task.checkCancellation()
                for var s in made.reversed() {
                    // The one before it goes into the Trash, not away for good.
                    if let old = saved.first(where: { $0.id == s.id }) {
                        if url(old) != url(s) {
                            try? FileManager.default.trashItem(at: url(old), resultingItemURL: nil)
                            s.file = Self.named(s.file, as: old.file)
                        }
                        saved.removeAll { $0.id == s.id }
                    }
                    saved.insert(s, at: 0)
                }
                write()
                drop(k)
            } catch  where Task.isCancelled || error is CancellationError {} catch {
                var off = (error as NSError).domain == NSURLErrorDomain
                switch error as? Fault {
                case .offline, .slow: off = true
                default: break
                }  // a line that hangs is no line
                if off {
                    on = false
                    rest()
                } else {
                    under[k]?.fault = error.localizedDescription
                }
            }
            works[k] = nil
            ProcessInfo.processInfo.endActivity(awake)
            // Without a line the next would fail as this one did, at once and again: all of them wait.
            if on { go() }
        }
    }
}

/// One thing being fetched, away from the main thread.
struct Fetch: Sendable {
    let video: Video, want: Want
    init(_ c: Shelf.Coming) {
        video = c.video
        want = c.want
    }
    /// Whether this Mac opens AV1 (M3 and later). Above 1080p YouTube has only that and VP9, which no app of Apple's
    /// opens in a file.
    #if CHECK
        static let modern = true  // a test machine has no such chip
    #else
        static let modern = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    #endif

    /// The pictures one may choose from, the highest first, one of each height: H.264 as far as it goes, for it opens
    /// everywhere.
    static func pictures(_ all: [YouTube.Whole]) -> [YouTube.Whole] {
        var best: [Int: YouTube.Whole] = [:]
        func rank(_ w: YouTube.Whole) -> (Int, Int, Int, Int) {
            (w.form == .h264 ? 1 : 0, w.bright ? 0 : 1, w.rate, w.bits)
        }
        for w in all where w.height > 0 && (w.form == .h264 || (w.form == .av1 && modern)) {
            if let b = best[w.height], rank(b) >= rank(w) { continue }
            best[w.height] = w
        }
        return best.values.sorted { $0.height > $1.height }
    }
    /// The recorded sound and, after it, the dubs in the preferred languages; the one to be heard by itself stands
    /// first.
    static func sounds(_ all: [YouTube.Whole]) -> [YouTube.Whole] {
        let aac = all.filter { $0.form == .aac }.sorted { $0.bits > $1.bits }
        guard let own = aac.first(where: { $0.track?.original ?? true }) else { return Array(aac.prefix(1)) }
        func lang(_ w: YouTube.Whole) -> String {
            Tongue.base(w.track?.id.split(separator: ".").first.map(String.init) ?? "")
        }
        var dubs: [YouTube.Whole] = []
        for l in Choice.languages.map(Tongue.base) where l != lang(own) {
            if let w = aac.first(where: { lang($0) == l && $0.track?.original == false }) { dubs.append(w) }
        }
        if Choice.audio,
            let first = Choice.languages.map(Tongue.base).first(where: { l in
                l == lang(own) || dubs.contains { lang($0) == l }
            }), first != lang(own), let i = dubs.firstIndex(where: { lang($0) == first })
        {
            return [dubs.remove(at: i), own] + dubs
        }
        return [own] + dubs
    }

    @concurrent func run(_ here: (Saved, URL)?, _ told: @escaping @Sendable (Int, Int) -> Void) async throws -> [Saved]
    {
        if let (s, u) = here {
            let out = try free(try folder(), named(s.video), u.pathExtension)
            try FileManager.default.copyItem(at: u, to: out)
            var n = s
            n.file = path(out)
            n.want = want
            return [n]
        }
        let tube = YouTube.shared
        let id = video.id
        async let around = try? tube.page(id, who: nil)
        let reel = try await tube.facts(id)
        guard !reel.live else { throw Fault.refused("The stream is still on.") }
        let page = await around
        let long = reel.seconds
        let from = max(0, want.from ?? 0)
        let whole = want.from == nil
        var full = video
        if full.title.isEmpty { full.title = reel.video.title }
        if full.channel.isEmpty {
            full.channel = reel.video.channel
            full.channelID = reel.video.channelID
        }
        if full.length.isEmpty { full.length = reel.video.length }
        let place = try folder()
        let name = named(full)

        if want.kind == .cover {
            let d = try await cover(id, big: true)
            return [try finish(full, d, place, name, "jpg", want)]
        }
        let captions = subtitles(reel)
        if want.kind == .words {
            guard !captions.isEmpty else { throw Fault.refused("This video has no subtitles.") }
            var out: [Saved] = []
            for c in captions {
                var w = want
                w.lang = Tongue.base(c.lang)
                out.append(
                    try finish(
                        full, Data(Self.srt(Self.cut(try await tube.cues(c), want.from, want.to)).utf8), place,
                        name + "." + c.lang, "srt", w))
            }
            return out
        }
        let all = try await tube.wholes(id)
        let sounds = Self.sounds(all)
        let pictures = Self.pictures(all)
        let most = want.most ?? Choice.quality
        // The best not over the height asked for; where all are higher, the lowest.
        let picture = want.kind == .sound ? nil : pictures.first { most == 0 || $0.height <= most } ?? pictures.last
        guard want.kind == .sound || picture != nil, let main = picture ?? sounds.first else { throw Fault.odd() }
        let to = min(want.to ?? .infinity, main.seconds > 0 ? main.seconds : long)
        // as YouTube rounds it
        if video.length.isEmpty { full.length = clock(Int((main.seconds > 0 ? main.seconds : long).rounded(.up))) }

        let temp = Shelf.half(want.key(id))
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        // The addresses open some four and a half seconds after they are given, the time of an advertisement (measured
        // 2026-12-27).
        try await Self.wait(main)
        let parts = [picture].compactMap(\.self) + (want.kind == .sound ? Array(sounds.prefix(1)) : sounds)
        var jobs: [(YouTube.Whole, Range<Int>, CMTime)] = []
        for p in parts {
            guard !whole else {
                jobs.append((p, 0..<p.size, .zero))
                continue
            }
            guard let x = Index(try await tube.get(p.url, range: p.index), after: p.index.upperBound + 1),
                let r = x.stretch(from, to)
            else { throw Fault.odd() }
            jobs.append((p, r.bytes, r.base))
        }
        let count = Count(jobs.reduce(0) { $0 + $1.1.count }, told)
        var files: [Mux.Source] = []
        for (n, j) in jobs.enumerated() {
            // Named by what they are: another quality asked for meanwhile, or a file YouTube has made anew, begins anew.
            let name = "\(n) \(j.0.tag) \(j.0.size) \(j.1.lowerBound).mp4"
            files.append(.init(file: try await Self.pieces(j.0, j.1, temp.appending(path: name), count), base: j.2))
        }

        var words: [Mux.Words] = []
        if picture != nil {
            for c in captions { if let q = try? await tube.cues(c) { words.append(.init(cues: q, lang: c.lang)) } }
        }
        if whole, !words.isEmpty {
            Disk.write(words.map { Shelf.Said(lang: $0.lang, cues: $0.cues) }, Shelf.words(id))
        }
        try Task.checkCancellation()
        // With one sound alone YouTube does not say its language; what its machine wrote down does.
        let spoken = (reel.spoken ?? reel.captions.first(where: \.machine)?.lang).map(Tongue.base)
        let heard = picture == nil ? files[...] : files.dropFirst()
        let chapters =
            page?.chapters.isEmpty == false ? page?.chapters ?? [] : Chapter.read(reel.text, least: 2, within: long)
        let mux = Mux(
            picture: picture == nil ? nil : files[0],
            sounds: zip(heard, sounds).map { u, s in
                Mux.Sound(
                    from: u,
                    lang: s.track.map { Tongue.base($0.id.split(separator: ".").first.map(String.init) ?? "") }
                        ?? spoken, name: s.track.map { $0.name + ($0.original ? " (Original)" : "") })
            },
            words: words, chapters: chapters,
            facts: .init(
                title: full.title, channel: full.channel, text: reel.text, date: Self.day(page?.date ?? ""),
                link: "https://www.youtube.com/watch?v=\(id)", cover: try? await cover(id, big: false)), from: from,
            to: to)
        let made = temp.appending(path: "made." + (picture == nil ? "m4a" : "mp4"))
        try? FileManager.default.removeItem(at: made)
        try await mux.write(made)
        try Task.checkCancellation()
        let out = try free(place, name, picture == nil ? "m4a" : "mp4")
        try FileManager.default.moveItem(at: made, to: out)
        let top = max(picture?.height ?? 0, all.map(\.height).max() ?? 0)
        return [
            Saved(
                video: full, file: path(out),
                less: whole && most == 0 && picture.map { $0.height < top } == true ? true : nil,
                want: want == Want() ? nil : want, height: picture?.height, size: Self.weigh(out))
        ]
    }

    // MARK: names and places

    private func folder() throws -> URL {
        var u = Choice.folder.map { URL(filePath: $0) } ?? Shelf.usual
        if let f = want.folder { u.append(path: Self.clean(f)) }
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// A name as Finder takes it: the slash is kept as a colon, which Finder shows as a slash; 255 bytes at most.
    private static func clean(_ s: String) -> String {
        var n = s.replacing("/", with: ":").replacing("\n", with: " ")
        while n.utf8.count > 190 { n.removeLast() }
        return n.hasPrefix(".") ? "_" + n : n
    }
    private func named(_ v: Video) -> String {
        func at(_ s: Double) -> String { clock(Int(s)).replacing(":", with: ".") }
        let part = want.name ?? want.from.map { at($0) + "-" + at(want.to ?? 0) }
        return Self.clean(
            (want.number.map { String(format: "%02d ", $0) } ?? "") + v.channel + " - " + v.title
                + (part.map { " (\($0))" } ?? ""))
    }
    private func free(_ f: URL, _ name: String, _ ext: String) throws -> URL {
        var n = 1
        var u = f.appending(path: name + "." + ext)
        while FileManager.default.fileExists(atPath: u.path) {
            n += 1
            u = f.appending(path: "\(name) \(n).\(ext)")
        }
        return u
    }
    private func path(_ u: URL) -> String {
        u.path.hasPrefix(Shelf.usual.path + "/") ? String(u.path.dropFirst(Shelf.usual.path.count + 1)) : u.path
    }
    private func finish(_ v: Video, _ d: Data, _ f: URL, _ name: String, _ ext: String, _ w: Want) throws -> Saved {
        let u = try free(f, name, ext)
        try d.write(to: u, options: .atomic)
        return Saved(video: v, file: path(u), want: w, size: d.count)
    }
    /// The lines of a part, by the part's own clock.
    private static func cut(_ l: [Cue], _ from: Double?, _ to: Double?) -> [Cue] {
        guard let from else { return l }
        let to = to ?? .infinity
        return l.filter { $0.to > from && $0.from < to }.map {
            Cue(from: max(0, $0.from - from), to: min(to, $0.to) - from, text: $0.text)
        }
    }
    private static func weigh(_ u: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int
    }
    /// «Dec 1, 2026» as a file wants it.
    private static func day(_ s: String) -> String {
        guard let m = s.firstMatch(of: #/[A-Z][a-z]{2} [0-9]{1,2}, [0-9]{4}/#),
            let d = try? Date(
                String(m.output),
                strategy: Date.ParseStrategy(
                    format: "\(month: .abbreviated) \(day: .defaultDigits), \(year: .defaultDigits)",
                    locale: Locale(identifier: "en_US"), timeZone: .gmt))
        else { return "" }
        return d.formatted(.iso8601.year().month().day())
    }

    // MARK: what goes with it

    /// The words as spoken, and those somebody wrote in the preferred languages.
    private func subtitles(_ r: Reel) -> [Caption] {
        var out = [r.caption].compactMap(\.self)
        var had = Set(out.map { Tongue.base($0.lang) })
        for l in Choice.languages.map(Tongue.base) where !had.contains(l) {
            if let c = r.captions.first(where: { !$0.machine && Tongue.base($0.lang) == l }) {
                out.append(c)
                had.insert(l)
            }
        }
        return out
    }
    private func cover(_ id: String, big: Bool) async throws -> Data {
        for n in (big ? ["maxresdefault"] : []) + ["hq720", "hqdefault"] {
            if let u = URL(string: "https://i.ytimg.com/vi/\(id)/\(n).jpg"),
                let (d, r) = try? await bareNet.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200
            {
                return d
            }
        }
        throw Fault.refused("The cover did not come.")
    }
    static func srt(_ l: [Cue]) -> String {
        func t(_ s: Double) -> String {
            let ms = Int((s * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return l.enumerated().map { "\($0 + 1)\n\(t($1.from)) --> \(t($1.to))\n\($1.text)\n" }.joined(separator: "\n")
    }

    // MARK: the bytes

    private final class Count: @unchecked Sendable {  // @unchecked: behind the lock
        private let lock = NSLock(), all: Int, told: @Sendable (Int, Int) -> Void
        private var have = 0, last = Date.distantPast
        init(_ n: Int, _ f: @escaping @Sendable (Int, Int) -> Void) {
            all = n
            told = f
            f(0, n)
        }
        func add(_ n: Int) {
            lock.withLock {
                have += n
                if last < .now - 0.1 || have >= all {
                    last = .now
                    told(have, all)
                }
            }
        }
    }
    private static func wait(_ w: YouTube.Whole) async throws {
        let from = Date.now
        let some = min(w.size - 1, max(0, w.size - 1000))...(w.size - 1)
        while true {
            do {
                _ = try await YouTube.shared.get(w.url, range: some)
                return
            } catch let e as Fault {
                guard case .changed(let m) = e, m.hasPrefix("answer 403"), from > .now - 40 else { throw e }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
    }
    /// The head and the bytes asked for, by four megabytes, six at a time, written in their order.
    private static func pieces(_ w: YouTube.Whole, _ bytes: Range<Int>, _ out: URL, _ count: Count) async throws -> URL
    {
        let step = 4 << 20
        var all = stride(from: bytes.lowerBound, to: bytes.upperBound, by: step).map {
            $0...min(bytes.upperBound, $0 + step) - 1
        }
        if bytes.lowerBound > 0 { all.insert(0...w.head - 1, at: 0) }
        // Of a whole file what has come already stays, in whole pieces.
        let had = bytes.lowerBound == 0 ? weigh(out) ?? 0 : 0
        let skip = had == bytes.count ? all.count : min(had / step, all.count - 1)
        if skip == 0 { FileManager.default.createFile(atPath: out.path, contents: nil) }
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        let ready = min(skip * step, bytes.count)
        try h.truncate(atOffset: UInt64(ready))
        count.add(ready)
        try await withThrowingTaskGroup(of: (Int, Data).self) { g in
            var asked = skip
            var written = skip
            var under = 0
            var early: [Int: Data] = [:]
            // Those that wait in memory for one that is late: sixteen at most, 64 MB.
            func ask() {
                while under < 6, asked < all.count, asked - written < 16 {
                    let i = asked
                    let r = all[i]
                    asked += 1
                    under += 1
                    g.addTask { (i, try await piece(w.url, r)) }
                }
            }
            ask()
            while let (i, d) = try await g.next() {
                under -= 1
                count.add(d.count)
                early[i] = d
                while let d = early.removeValue(forKey: written) {
                    try h.write(contentsOf: d)
                    written += 1
                }
                ask()
            }
        }
        return out
    }
    /// A line that drops for some seconds is not told; a longer one ends the attempt, and the next goes on from here.
    private static func piece(_ u: URL, _ r: ClosedRange<Int>) async throws -> Data {
        for wait in [1.0, 3, 8] {
            do { return try await YouTube.shared.get(u, range: r) } catch is CancellationError {
                throw CancellationError()
            } catch { try await Task.sleep(for: .seconds(wait)) }
        }
        return try await YouTube.shared.get(u, range: r)
    }
}
