import AVFoundation
import Foundation

/// YouTube's HLS list, cut to what is to be seen: the sound as it was recorded, the dubs only for who asks for one, and
/// the heights from the best down.
struct Playlist: Sendable {
    struct Form: Sendable {
        var height: Int, rate: Double, bits: Int, vp9: Bool, head: String, url: String, sound: String?
    }
    var forms: [Form], sounds: [String: String]  // sound: group -> its line
    // group -> the other lines; a track's own loudness
    var dubs: [String: [String]] = [:], louds: [String: Double] = [:]
    var files: [String: YouTube.Whole] = [:]  // the name of a list of pieces -> the file it is made of (`init(_:_:)`)

    init(_ text: String) throws {
        let lines = text.split(separator: "\n").map(String.init)
        // NAME=value or NAME="value, with commas"; the name follows a colon or a comma, for AUDIO-ID must not pass for
        // AUDIO.
        func field(_ l: String, _ k: String) -> String? {
            guard let r = l.range(of: ":\(k)=") ?? l.range(of: ",\(k)=") else { return nil }
            let rest = l[r.upperBound...]
            return rest.first == "\""
                ? String(rest.dropFirst().prefix { $0 != "\"" }) : String(rest.prefix { $0 != "," })
        }
        var s: [String: String] = [:]
        var f: [Form] = []
        var voices: [String: [String]] = [:]
        for (i, l) in lines.enumerated() {
            if l.hasPrefix("#EXT-X-MEDIA:"), field(l, "TYPE") == "AUDIO", let g = field(l, "GROUP-ID") {
                // The track goes under YouTube's own number for it, by which the player finds it again.
                let id = field(l, "YT-EXT-AUDIO-CONTENT-ID")
                let named = id.map { l.replacing(#/NAME="[^"]*"/#, with: "NAME=\"\($0)\"") } ?? l
                if let id { louds[id] = field(l, "YT-EXT-ABSOLUTE-LOUDNESS").flatMap(Double.init) }
                voices[g, default: []].append(named)
                if s[g] == nil || field(l, "NAME")?.hasSuffix("original") == true { s[g] = named }
            } else if l.hasPrefix("#EXT-X-STREAM-INF:"), i + 1 < lines.count,
                let size = field(l, "RESOLUTION")?.split(separator: "x"), size.count == 2, let w = Int(size[0]),
                let h = Int(size[1]), field(l, "VIDEO-RANGE") ?? "SDR" == "SDR"
            {
                f.append(
                    Form(
                        height: min(w, h), rate: Double(field(l, "FRAME-RATE") ?? "") ?? 30,
                        bits: Int(field(l, "BANDWIDTH") ?? "") ?? 0, vp9: field(l, "CODECS")?.contains("vp09") == true,
                        head: l.replacing(#/,SUBTITLES="[^"]*"/#, with: ""), url: lines[i + 1], sound: field(l, "AUDIO")
                    ))
            }
        }
        // The list's own subtitles are left out (the app draws them), and a name of theirs left behind would stop the
        // player (-12642).
        // Of one height: the smoother, then VP9 (as good as H.264 at half the bits), then the richer. Nothing over
        // 2160: no Mac's own screen has many more lines.
        var best: [Int: Form] = [:]
        for x in f where x.height <= 2160 {
            if let b = best[x.height], (b.rate, b.vp9 ? 1 : 0, b.bits) >= (x.rate, x.vp9 ? 1 : 0, x.bits) { continue }
            best[x.height] = x
        }
        forms = best.values.sorted { $0.height > $1.height }
        // Never by the Mac's language: a dub is played only when it is chosen.
        dubs = voices.reduce(into: [:]) { d, v in
            d[v.key] = v.value.filter { $0 != s[v.key] }.map {
                $0.replacing("DEFAULT=YES", with: "DEFAULT=NO").replacing("AUTOSELECT=YES", with: "AUTOSELECT=NO")
            }
        }
        sounds = s.mapValues { $0.replacing("DEFAULT=NO", with: "DEFAULT=YES") }
        guard !forms.isEmpty else { throw Fault.odd() }
    }
    /// The best comes first, and the player is told to begin with the first. The lower ones, down to 360, are for a
    /// line that cannot carry it.
    /// `most`: a height chosen by hand; then that one alone, or the nearest under it, whatever the size of the picture.
    func text(_ most: Int) -> String {
        let used =
            most > 0
            ? [forms.first { $0.height <= most } ?? forms[forms.count - 1]]
            : forms.filter { $0.height >= 360 || $0.height == forms[0].height }
        return "#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n"
            + Set(used.compactMap(\.sound)).sorted().flatMap { [sounds[$0]].compactMap(\.self) + (dubs[$0] ?? []) }
            .joined(separator: "\n") + "\n" + used.map { $0.head + "\n" + $0.url }.joined(separator: "\n") + "\n"
    }
}

extension Playlist {
    /// The same list out of the whole files. All heights in one form, for AVPlayer goes from height to height without a
    /// break only so: AV1 where the Mac
    /// has it in its chip and the video has it as high as the other, else H.264. VP9 lies there in WebM, which
    /// AVFoundation does not read.
    init(_ all: [YouTube.Whole], _ id: String) throws {
        func tall(_ f: YouTube.Whole.Form) -> [Int: YouTube.Whole] {
            all.filter { $0.form == f && !$0.bright && (1...2160).contains($0.height) }.reduce(into: [:]) { d, w in
                if let b = d[w.height], (b.rate, b.bits) >= (w.rate, w.bits) { return }
                d[w.height] = w
            }
        }
        let new = Fetch.modern ? tall(.av1) : [:]
        let old = tall(.h264)
        let used = (new.keys.max() ?? 0) >= (old.keys.max() ?? 1) ? new : old
        // Two channels before six: 141 and 140 are YouTube's stereo, the richer first.
        var voices: [String: YouTube.Whole] = [:]
        func rank(_ w: YouTube.Whole) -> (Int, Int) { ([141: 2, 140: 1][w.tag] ?? 0, w.bits) }
        for w in all where w.form == .aac {
            let k = w.track?.id ?? ""
            if let b = voices[k], rank(b) >= rank(w) { continue }
            voices[k] = w
        }
        guard !used.isEmpty,
            let own = voices.first(where: { $0.value.track?.original == true }) ?? voices[""].map({ ("", $0) })
                ?? voices.first
        else { throw Fault.odd() }
        func address(_ n: String) -> String { "vidimus://\(id)/\(n)" }
        func line(_ k: String, _ first: Bool) -> String {
            let y = first ? "YES" : "NO"
            return
                "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"\(k.isEmpty ? "original" : k)\",DEFAULT=\(y),AUTOSELECT=\(y),URI=\"\(address("sound-\(k).m3u8"))\""
        }
        sounds = ["a": line(own.key, true)]
        dubs = ["a": voices.keys.filter { $0 != own.key }.sorted().map { line($0, false) }]
        louds = voices.compactMapValues(\.loud)
        louds[""] = nil
        files = [:]
        for (k, w) in voices { files["sound-\(k).m3u8"] = w }
        forms = used.values.sorted { $0.height > $1.height }.map { w in
            Form(
                height: w.height, rate: Double(w.rate), bits: w.bits, vp9: false,
                head:
                    "#EXT-X-STREAM-INF:BANDWIDTH=\(w.bits + own.value.bits),CODECS=\"\(w.codec),\(own.value.codec)\",RESOLUTION=\(w.wide)x\(w.high),FRAME-RATE=\(w.rate),AUDIO=\"a\"",
                url: address("\(w.tag).m3u8"), sound: "a")
        }
        for w in used.values { files["\(w.tag).m3u8"] = w }
    }
}

/// Hands our own list to AVPlayer under the address vidimus://ID; the pieces themselves it takes from YouTube. Of the
/// whole files a list of pieces is made
/// when the player asks for it, so only the heights it plays are looked into.
final class Loader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    let text: String, files: [String: YouTube.Whole]
    static let queue = DispatchQueue(label: "loader")
    init(_ t: String, _ f: [String: YouTube.Whole] = [:]) {
        text = t
        files = f
    }
    func resourceLoader(
        _: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard r.request.url?.scheme == "vidimus" else { return false }
        r.contentInformationRequest?.contentType = "public.m3u-playlist"
        r.contentInformationRequest?.isByteRangeAccessSupported = false
        guard let w = r.request.url.flatMap({ files[$0.lastPathComponent] }) else {
            r.dataRequest?.respond(with: Data(text.utf8))
            r.finishLoading()
            return true
        }
        Task {
            let list: Result<String, Error>
            do {
                guard
                    let l = Pieces.list(
                        w.url, head: w.head, index: try await YouTube.shared.get(w.url, range: w.index),
                        after: w.index.upperBound + 1)
                else { throw Fault.odd() }
                list = .success(l.0)
            } catch { list = .failure(error) }
            Self.queue.async {
                if r.isCancelled || r.isFinished { return }
                switch list {
                case .success(let t):
                    r.dataRequest?.respond(with: Data(t.utf8))
                    r.finishLoading()
                case .failure(let e): r.finishLoading(with: e)
                }
            }
        }
        return true
    }
}

struct Cue: Codable, Sendable { var from: Double, to: Double, text: String }
extension YouTube {
    func playlist(_ r: Reel) async throws -> Playlist {
        try Playlist(String(decoding: try await get(r.list), as: UTF8.self))
    }
    /// The subtitles in YouTube's own JSON: every event with its words.
    /// Translated ones (`tlang`) YouTube answers with 429, a guest and a sign-in alike: they want the key only its own
    /// page makes (measured 2026-12-27).
    func cues(_ c: Caption) async throws -> [Cue] {
        var u = URLComponents(url: c.url, resolvingAgainstBaseURL: false)!
        u.queryItems = (u.queryItems ?? []).filter { $0.name != "fmt" } + [URLQueryItem(name: "fmt", value: "json3")]
        let j = J(try? JSONSerialization.jsonObject(with: try await get(u.url!)))
        guard j["events"].there else { throw Fault.odd() }
        var out: [Cue] = []
        for e in j["events"].array {
            let t = e["segs"].array.map { $0["utf8"].text }.joined().replacing("\u{200B}", with: "").trimmingCharacters(
                in: .whitespacesAndNewlines)  // YouTube pads the lines of some with spaces of no width
            guard !t.isEmpty else { continue }
            let from = (e["tStartMs"].number ?? 0) / 1000
            // A machine's lines overlap, each lasting while the next is spoken: a line ends where the next begins.
            if let l = out.indices.last, out[l].to > from { out[l].to = from }
            out.append(Cue(from: from, to: from + (e["dDurationMs"].number ?? 3000) / 1000, text: t))
        }
        return out
    }
}
