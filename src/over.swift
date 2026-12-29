import NaturalLanguage
import CryptoKit
import SwiftUI
@preconcurrency import Translation

// What lies over a video beside what YouTube gives: the sponsors in it, where people watch again, its words in another
// language.

/// A stretch in which the author speaks for a sponsor.
struct Gap: Hashable, Sendable { var from: Double, to: Double }

extension YouTube {
    /// From SponsorBlock, an open base people fill by hand (CC BY-NC-SA 4.0: named in About, and never for money). It
    /// is asked by the first four
    /// characters of a hash of the number, so what comes back is about some hundred videos and it does not learn which
    /// one is watched.
    nonisolated static func gaps(_ id: String) async -> [Gap] {
        let hash = SHA256.hash(data: Data(id.utf8)).prefix(2).map { String(format: "%02x", $0) }.joined()
        var u = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/" + hash)!
        u.queryItems = [
            URLQueryItem(name: "categories", value: "[\"sponsor\"]"),
            URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
        ]
        struct One: Decodable {
            struct Part: Decodable { var segment: [Double] }
            var videoID: String, segments: [Part]
        }
        // Nobody has marked anything: 404. Without an answer the video is watched as it is.
        guard let u = u.url, let (d, _) = try? await bareNet.data(for: URLRequest(url: u, timeoutInterval: 10)),
            let all = try? JSONDecoder().decode([One].self, from: d)
        else { return [] }
        return Gap.joined(
            all.first { $0.videoID == id }?.segments.compactMap {
                $0.segment.count == 2 ? Gap(from: $0.segment[0], to: $0.segment[1]) : nil
            } ?? [])
    }
}
extension Gap {
    /// Two that touch or lie over each other are one, or a skip would land in the next; one under a second is over
    /// before a hand moves.
    static func joined(_ l: [Gap]) -> [Gap] {
        l.sorted { $0.from < $1.from }.reduce(into: []) { out, g in
            if let p = out.last, g.from <= p.to + 1 { out[out.count - 1].to = max(p.to, g.to) } else { out.append(g) }
        }.filter { $0.to - $0.from >= 1 }
    }
}

/// How often each part of a video is watched again, as a low hill on the line; YouTube tells it for videos seen by
/// many.
struct Heat: Shape {
    var parts: [Double]
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard parts.count > 2 else { return p }
        let step = r.width / CGFloat(parts.count)
        let dots = parts.enumerated().map { CGPoint(x: (CGFloat($0) + 0.5) * step, y: r.maxY - CGFloat($1) * r.height) }
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: dots[0].y))
        p.addLine(to: dots[0])
        // Through the middles, bent at the points: smooth, and never over the highest.
        for (a, b) in zip(dots, dots.dropFirst()) {
            p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        p.addLine(to: dots[dots.count - 1])
        p.addLine(to: CGPoint(x: r.maxX, y: dots[dots.count - 1].y))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Words put into another language by the Mac itself. YouTube's own translations are not to be counted on: it answers
/// 429 to a guest, to its own page
/// and with its page's key alike (measured 2026-12-27; yt-dlp's issue 13831).
enum Interpreter {
    /// YouTube's code to the Mac's.
    static func tongue(_ c: String) -> Locale.Language {
        Locale.Language(identifier: ["iw": "he", "no": "nb", "fil": "tl"][c] ?? c)
    }
    /// nil: it does not know this pair; false: its languages are still to be fetched.
    nonisolated static func knows(_ from: String, _ to: String) async -> Bool? {
        switch await LanguageAvailability().status(from: tongue(from), to: tongue(to)) {
        case .installed: true
        case .supported: false
        default: nil
        }
    }
    /// The language of a few written words; names, links and times say nothing of it. Where they are too few to tell,
    /// Latin letters are taken for English,
    /// the language most of YouTube writes in; nil: no letters to go by.
    nonisolated static func spoken(_ s: String) -> String? {
        let t = s.replacing(#/(@|https?:)\S+/#, with: " ")
        let r = NLLanguageRecognizer()
        r.processString(t)
        if let (l, sure) = r.languageHypotheses(withMaximum: 1).first, sure > 0.5 { return Tongue.base(l.rawValue) }
        return t.unicodeScalars.lazy.filter { $0.properties.isAlphabetic && $0.value < 0x250 }.prefix(3).count == 3
            ? "en" : nil
    }
    nonisolated static func has(_ from: Locale.Language, _ to: Locale.Language) async -> Bool {
        await LanguageAvailability().status(from: from, to: to) == .installed
    }
    /// Lines of speech are cut where the screen ends and not where the thought does, and a piece of a sentence is
    /// translated badly: so they go by sentences.
    struct Sentence: Sendable { var lines: Range<Int>, text: String }
    static func sentences(_ l: [Cue]) -> [Sentence] {
        var out: [Sentence] = []
        var from = 0
        for i in l.indices {
            let t = l[i].text
            let last = i == l.count - 1
            let ends = t.last.map { ".?!…。？！\"»”)]".contains($0) } == true
            let pause = !last && l[i + 1].from - l[i].to > 1.5
            if last || ends || pause || i - from >= 5 {
                out.append(
                    Sentence(
                        lines: from..<i + 1,
                        text: l[from...i].map { $0.text.replacing("\n", with: " ") }.joined(separator: " ")))
                from = i + 1
            }
        }
        return out
    }
    /// Between words, by their spaces; where the letters are of a script that has none (Thai, Chinese, Japanese), by
    /// the system's own knowledge of words,
    /// a mark staying with the word before it.
    static func pieces(_ s: String) -> [String] {
        s.split(separator: " ").flatMap { w -> [String] in
            guard
                w.unicodeScalars.contains(where: {
                    (0x0E00...0x0EFF).contains($0.value) || (0x1000...0x109F).contains($0.value)
                        || (0x1780...0x17FF).contains($0.value) || (0x3040...0x30FF).contains($0.value)
                        || (0x3400...0x9FFF).contains($0.value)
                })
            else { return [" " + w] }
            var starts: [String.Index] = []
            w.enumerateSubstrings(in: w.startIndex..., options: [.byWords, .substringNotRequired]) { _, r, _, _ in
                starts.append(r.lowerBound)
            }
            let cuts = [w.startIndex] + starts.dropFirst() + [w.endIndex]
            return zip(cuts, cuts.dropFirst()).enumerated().map { ($0 == 0 ? " " : "") + w[$1.0..<$1.1] }
        }
    }
    /// The translated sentence laid over the same moments, each line getting as much of it as it had of the original,
    /// cut between words.
    static func laid(_ s: String, over l: ArraySlice<Cue>) -> [Cue] {
        let words = pieces(s)
        let all = max(1, l.reduce(0) { $0 + $1.text.count })
        let long = words.reduce(0) { $0 + $1.count }
        var out: [Cue] = []
        var at = 0
        var given = 0
        var read = 0
        for (i, c) in zip(l.indices, l) {
            read += c.text.count
            let upTo = Double(read) / Double(all) * Double(long)
            var mine = ""
            while at < words.count, i == l.endIndex - 1 || Double(given) + Double(words[at].count) / 2 < upTo {
                mine += words[at]
                given += words[at].count
                at += 1
            }
            // Fewer words than lines: the line before stands on, and the first to have any begins with the sentence.
            if mine.isEmpty {
                if !out.isEmpty { out[out.count - 1].to = c.to }
            } else {
                out.append(
                    Cue(
                        from: out.isEmpty ? l.first?.from ?? c.from : c.from, to: c.to,
                        text: mine.trimmingCharacters(in: .whitespaces)))
            }
        }
        return out
    }
    /// Always the piece being watched and what follows it, wherever it is jumped to meanwhile; then what was passed
    /// over. The first words come within a second.
    /// `had`: what was translated before, by the number of the sentence.
    @MainActor static func translate(
        _ l: [Cue], _ from: String, _ to: String, had: [Int: [Cue]], now: @MainActor () -> Double,
        got: @MainActor ([Int: [Cue]]) -> Void
    ) async throws {
        let all = sentences(l)
        var done = had
        var size = 12
        got(done)
        guard done.count < all.count else { return }
        let session = TranslationSession(installedSource: tongue(from), target: tongue(to))
        while done.count < all.count {
            let at = now()
            let here = all.firstIndex { l[$0.lines.upperBound - 1].to > at } ?? 0
            let part = Array((Array(here..<all.count) + Array(0..<here)).filter { done[$0] == nil }.prefix(size))
            size = 30
            nonisolated(unsafe) let asked = part.map {
                TranslationSession.Request(sourceText: all[$0].text, clientIdentifier: "\($0)")
            }  // made here and used nowhere else
            let r = try await session.translations(from: asked)
            try Task.checkCancellation()
            for x in r {
                if let n = x.clientIdentifier.flatMap(Int.init), all.indices.contains(n) {
                    done[n] = laid(x.targetText, over: l[all[n].lines])
                }
            }
            // One it gave nothing for stands as it was spoken, or it would be asked for without end.
            for n in part where done[n] == nil { done[n] = Array(l[all[n].lines]) }
            got(done)
        }
    }
}
