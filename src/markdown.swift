import Foundation

/// «Save as Markdown»: all of a video a language model can use, in one file.
enum Markdown {
    static var folder: URL { AppFolder.test ?? Choice.notes.map { URL(filePath: $0) } ?? .downloadsDirectory }
    static let threads = 200, unfolded = 40

    struct Made: Sendable { var file: URL, title: String, lacks: [String] }  // lacks: what YouTube has and did not give
    static func file(_ v: Video) async throws -> Made {
        let (text, title, lacks) = try await text(v.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = title.replacing(#/[\/:\\\n\t]+/#, with: " ").trimmingCharacters(in: .whitespaces)
        while name.utf8.count > 160 { name.removeLast() }
        let stamp = Date.now.formatted(
            .verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)-\(second: .twoDigits)",
                timeZone: .current, calendar: .init(identifier: .gregorian)))
        var u = folder.appending(path: "\(stamp) \(name).md")
        var n = 1
        while FileManager.default.fileExists(atPath: u.path) {
            n += 1
            u = folder.appending(path: "\(stamp) \(name) \(n).md")
        }
        try Data(text.utf8).write(to: u, options: .atomic)
        return Made(file: u, title: title, lacks: lacks)
    }

    static func text(_ id: String) async throws -> (String, String, [String]) {
        let y = YouTube.shared
        let r = try await y.facts(id)
        async let around = y.page(id, who: nil)
        async let spoken: [Cue]? = { if let c = r.caption { return try await y.cues(c) } else { return nil } }()
        let p = try? await around
        let cues = (try? await spoken) ?? nil
        var lacks: [String] = []
        if p == nil { lacks.append("the date, the chapters and the comments") }
        if r.caption != nil, cues?.isEmpty != false { lacks.append("the transcript") }
        var o = ["# " + r.video.title, "https://www.youtube.com/watch?v=\(id)", ""]
        func fact(_ n: String, _ v: String?) { if let v, !v.isEmpty { o.append("- \(n): \(v)") } }
        fact(
            "Channel",
            r.video.channel + (p?.channel.map { ", " + $0.subs } ?? "")
                + (r.video.channelID.map { ", https://www.youtube.com/channel/\($0)" } ?? ""))
        fact("Published", p?.date)
        fact("Length", r.live ? "live now" : clock(Int(r.seconds)))
        fact("Views", p?.views.isEmpty == false ? p?.views : "\(r.views)")
        fact("Likes", p?.likes)
        fact(
            "Saved",
            Date.now.formatted(
                .iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon)))
        if !r.text.isEmpty { o += ["", "## Description", "", r.text] }
        let chapters = p?.chapters ?? []
        if let c = r.caption, let cues, !cues.isEmpty {
            o +=
                ["", "## Transcript (\(c.lang), \(c.machine ? "machine recognition" : "written by hand"))", ""]
                + transcript(cues, chapters)
        } else {
            if !chapters.isEmpty {
                o += ["", "## Chapters", ""] + chapters.map { "- \(clock(Int($0.at))) \($0.title)" }
            }
            if !r.live {
                o += [
                    "", r.caption == nil ? "YouTube has no transcript of this video." : "The transcript did not come.",
                ]
            }
        }
        if let t = p?.comments {
            let (l, whole) = await comments(t)
            o += l
            if !whole { lacks.append(l.isEmpty ? "the comments" : "some of the comments") }
        }
        if let t = p?.chat {
            let (l, whole) = await chat(t, id, replay: p?.replay == true)
            o += l
            if !whole { lacks.append(l.isEmpty ? "the chat" : "a part of the chat") }
        }
        if !lacks.isEmpty { o += ["", "Did not come from YouTube: " + lacks.joined(separator: ", ") + "."] }
        return (o.joined(separator: "\n") + "\n", r.video.title, lacks)
    }
    /// Paragraphs of half a minute or so, ended at the end of a sentence where there is one.
    static func transcript(_ cues: [Cue], _ chapters: [Chapter]) -> [String] {
        var out: [String] = []
        var words: [String] = []
        var start = 0.0
        var left = chapters[...]
        func flush() {
            if !words.isEmpty {
                out += ["[\(clock(Int(start)))] " + words.joined(separator: " "), ""]
                words = []
            }
        }
        for c in cues {
            while let h = left.first, c.from >= h.at {
                flush()
                out += ["### \(clock(Int(h.at))) \(h.title)", ""]
                left.removeFirst()
            }
            let long = c.from - start
            if !words.isEmpty, long >= 45 || (long >= 30 && words.last?.last.map { ".?!…".contains($0) } == true) {
                flush()
            }
            if words.isEmpty { start = c.from }
            words.append(c.text.replacing(#/\s+/#, with: " "))
        }
        flush()
        return out
    }
    private static func comments(_ first: String) async -> ([String], Bool) {
        let y = YouTube.shared
        var all: [Comment] = []
        var token: String? = first
        var count = ""
        var whole = true
        while let t = token, all.count < threads {
            guard let c = try? await y.comments(t, who: nil, turning: false) else {
                whole = false
                break
            }
            all += c.list
            if !c.count.isEmpty { count = c.count }
            token = c.next
        }
        guard !all.isEmpty else { return ([], whole) }
        let wanted = all.filter { $0.more != nil }.prefix(unfolded)
        let answers = await withTaskGroup(of: (String, [Comment]?).self) { g in
            var left = wanted[...]
            var out: [String: [Comment]] = [:]
            func ask() {
                if let c = left.popFirst(), let m = c.more {
                    g.addTask { (c.id, try? await y.comments(m, who: nil, turning: false).list) }
                }
            }
            for _ in 0..<5 { ask() }
            while let (i, l) = await g.next() {
                if let l { out[i] = l } else { whole = false }
                ask()
            }
            return out
        }
        func line(_ c: Comment, _ inset: String) -> String {
            "\(inset)- **\(c.author)** (\([c.when, c.likes.isEmpty ? "" : "\(c.likes) likes", inset.isEmpty && c.replies > 0 ? "\(c.replies) replies" + ((answers[c.id]?.count ?? 0) < c.replies ? ", \(answers[c.id]?.count ?? 0) here" : "") : ""].filter { !$0.isEmpty }.joined(separator: ", "))): "
                + c.text.replacing("\n", with: "\n\(inset)  ")
        }
        return (
            ["", "## Comments (\(count.isEmpty ? "" : count + " in all, ")the top \(all.count) here)", ""]
                + all.flatMap { c in [line(c, "")] + (answers[c.id] ?? []).map { line($0, "  ") } }, whole
        )
    }
    /// The whole chat, not YouTube's choice of it, and with it what only ours has: the deleted, and of a stream that is
    /// on what was heard earlier.
    @MainActor private static func chat(_ first: String, _ id: String, replay: Bool) async -> ([String], Bool) {
        var token: String? = first
        var seen: Set<String> = []
        var lines: [Line] = []
        var idle = 0
        var whole = true
        var asked = false
        while let t = token, lines.count < 50000, idle < 3 {
            guard let c = try? await YouTube.shared.chat(t, at: replay ? lines.last?.at ?? 0 : nil) else {
                whole = false
                break
            }
            if !asked {
                asked = true
                if let a = c.all {
                    token = a
                    continue
                }
            }
            let new = c.lines.filter { seen.insert($0.id).inserted }
            lines += new
            idle = new.isEmpty ? idle + 1 : 0
            token = replay ? c.next : nil  // of a stream that is on: what the chat shows now
        }
        let record = Record(id)
        let begun = lines.lazy.compactMap { l in l.sent.flatMap { s in l.at.map { s - $0 } } }.first
        let ours = record.lines.filter { !seen.contains($0.id) }.map { l in
            var l = l
            if replay, let begun { l.at = l.sent.map { $0 - begun } }
            return l
        }
        if !ours.isEmpty { lines = (ours + lines).sorted { ($0.sent ?? 0) < ($1.sent ?? 0) } }
        guard !lines.isEmpty else { return ([], whole) }
        return (
            ["", "## Chat of the stream (\(lines.count) messages)", ""]
                + lines.map {
                    "- " + ($0.at.map { "[\(clock(Int(max(0, $0))))] " } ?? "") + "**\($0.author)**"
                        + ($0.paid.map { " (\($0))" } ?? "")
                        + ($0.gone == true || record.isGone($0.id) ? " (deleted)" : "") + ": " + $0.text
                }, whole
        )
    }
}
