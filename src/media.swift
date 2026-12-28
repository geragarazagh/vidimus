import AVFoundation
import Foundation

/// YouTube's HLS list, cut to what is to be seen: the sound as it was recorded, the dubs only for who asks for one, and the heights from the best down.
struct Playlist: Sendable {
    struct Form: Sendable { var height: Int, rate: Double, bits: Int, vp9: Bool, head: String, url: String, sound: String? }
    var forms: [Form], sounds: [String: String]         // sound: group -> its line
    var dubs: [String: [String]] = [:], louds: [String: Double] = [:]  // group -> the other lines; a track's own loudness

    init(_ text: String) throws {
        let lines = text.split(separator: "\n").map(String.init)
        // NAME=value or NAME="value, with commas"; the name follows a colon or a comma, for AUDIO-ID must not pass for AUDIO.
        func field(_ l: String, _ k: String) -> String? {
            guard let r = l.range(of: ":\(k)=") ?? l.range(of: ",\(k)=") else { return nil }
            let rest = l[r.upperBound...]
            return rest.first == "\"" ? String(rest.dropFirst().prefix { $0 != "\"" }) : String(rest.prefix { $0 != "," })
        }
        var s: [String: String] = [:], f: [Form] = [], voices: [String: [String]] = [:]
        for (i, l) in lines.enumerated() {
            if l.hasPrefix("#EXT-X-MEDIA:"), field(l, "TYPE") == "AUDIO", let g = field(l, "GROUP-ID") {
                // The track goes under YouTube's own number for it, by which the player finds it again.
                let id = field(l, "YT-EXT-AUDIO-CONTENT-ID"), named = id.map { l.replacing(#/NAME="[^"]*"/#, with: "NAME=\"\($0)\"") } ?? l
                if let id { louds[id] = field(l, "YT-EXT-ABSOLUTE-LOUDNESS").flatMap(Double.init) }
                voices[g, default: []].append(named)
                if s[g] == nil || field(l, "NAME")?.hasSuffix("original") == true { s[g] = named }
            } else if l.hasPrefix("#EXT-X-STREAM-INF:"), i + 1 < lines.count, let size = field(l, "RESOLUTION")?.split(separator: "x"), size.count == 2, let w = Int(size[0]), let h = Int(size[1]), field(l, "VIDEO-RANGE") ?? "SDR" == "SDR" {
                f.append(Form(height: min(w, h), rate: Double(field(l, "FRAME-RATE") ?? "") ?? 30, bits: Int(field(l, "BANDWIDTH") ?? "") ?? 0, vp9: field(l, "CODECS")?.contains("vp09") == true, head: l.replacing(#/,SUBTITLES="[^"]*"/#, with: ""), url: lines[i + 1], sound: field(l, "AUDIO")))
            }
        }
        // The list's own subtitles are left out (the app draws them), and a name of theirs left behind would stop the player (-12642).
        // Of one height: the smoother, then VP9 (as good as H.264 at half the bits), then the richer. Nothing over 2160: no Mac's own screen has many more lines.
        var best: [Int: Form] = [:]
        for x in f where x.height <= 2160 { if let b = best[x.height], (b.rate, b.vp9 ? 1 : 0, b.bits) >= (x.rate, x.vp9 ? 1 : 0, x.bits) { continue }; best[x.height] = x }
        forms = best.values.sorted { $0.height > $1.height }
        // Never by the Mac's language: a dub is played only when it is chosen.
        dubs = voices.reduce(into: [:]) { d, v in d[v.key] = v.value.filter { $0 != s[v.key] }.map { $0.replacing("DEFAULT=YES", with: "DEFAULT=NO").replacing("AUTOSELECT=YES", with: "AUTOSELECT=NO") } }
        sounds = s.mapValues { $0.replacing("DEFAULT=NO", with: "DEFAULT=YES") }
        guard !forms.isEmpty else { throw Fault.odd() }
    }
    /// The best comes first, and the player is told to begin with the first. The lower ones, down to 360, are for a line that cannot carry it.
    /// `most`: a height chosen by hand; then that one alone, or the nearest under it, whatever the size of the picture.
    func text(_ most: Int) -> String {
        let used = most > 0 ? [forms.first { $0.height <= most } ?? forms[forms.count - 1]] : forms.filter { $0.height >= 360 || $0.height == forms[0].height }
        return "#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n" + Set(used.compactMap(\.sound)).sorted().flatMap { [sounds[$0]].compactMap(\.self) + (dubs[$0] ?? []) }.joined(separator: "\n") + "\n" + used.map { $0.head + "\n" + $0.url }.joined(separator: "\n") + "\n"
    }
}

/// Hands our own list to AVPlayer under the address vidimus://ID; the pieces themselves it takes from YouTube.
final class Loader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    let text: String
    static let queue = DispatchQueue(label: "loader")
    init(_ t: String) { text = t }
    func resourceLoader(_: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        guard r.request.url?.scheme == "vidimus" else { return false }
        r.contentInformationRequest?.contentType = "public.m3u-playlist"; r.contentInformationRequest?.isByteRangeAccessSupported = false
        r.dataRequest?.respond(with: Data(text.utf8)); r.finishLoading()
        return true
    }
}

struct Cue: Codable, Sendable { var from: Double, to: Double, text: String }
extension YouTube {
    func playlist(_ r: Reel) async throws -> Playlist { try Playlist(String(decoding: try await get(r.list), as: UTF8.self)) }
    /// The subtitles in YouTube's own JSON: every event with its words.
    /// Translated ones (`tlang`) YouTube answers with 429, a guest and a sign-in alike: they want the key only its own page makes (measured 2026-12-27).
    func cues(_ c: Caption) async throws -> [Cue] {
        var u = URLComponents(url: c.url, resolvingAgainstBaseURL: false)!
        u.queryItems = (u.queryItems ?? []).filter { $0.name != "fmt" } + [URLQueryItem(name: "fmt", value: "json3")]
        let j = J(try? JSONSerialization.jsonObject(with: try await get(u.url!)))
        guard j["events"].there else { throw Fault.odd() }
        var out: [Cue] = []
        for e in j["events"].array {
            let t = e["segs"].array.map { $0["utf8"].text }.joined().replacing("\u{200B}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)      // YouTube pads the lines of some with spaces of no width
            guard !t.isEmpty else { continue }
            let from = (e["tStartMs"].number ?? 0) / 1000
            // A machine's lines overlap, each lasting while the next is spoken: a line ends where the next begins.
            if let l = out.indices.last, out[l].to > from { out[l].to = from }
            out.append(Cue(from: from, to: from + (e["dDurationMs"].number ?? 3000) / 1000, text: t))
        }
        return out
    }
}
