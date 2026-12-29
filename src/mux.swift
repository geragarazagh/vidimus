import AVFoundation
import Foundation

/// Puts what was fetched into one file, nothing encoded again: the picture, the sounds one may choose from, the
/// subtitles, the chapters, the cover and
/// who made it. All by AVFoundation (tried in macOS 27.2, 2026-12-27: AV1 in mp4, chapters seen by QuickTime and ffmpeg
/// alike).
struct Mux: Sendable {
    /// `base`: where in the video a file begins that has only a stretch of it. AVFoundation reads such a file as if its
    /// first piece stood at nought, and
    /// each track's first piece begins at another moment (measured 2026-12-27), so every sample is put back to its
    /// place.
    struct Source: Sendable { var file: URL, base = CMTime.zero }
    struct Sound: Sendable { var from: Source, lang: String?, name: String? }
    struct Words: Sendable { var cues: [Cue], lang: String }
    struct Facts: Sendable { var title = "", channel = "", text = "", date = "", link = "", cover: Data? = nil }
    var picture: Source?, sounds: [Sound], words: [Words] = [], chapters: [Chapter] = [], facts = Facts()
    /// The stretch of the video that goes in, by its own clock. AVFoundation reads YouTube's whole files twice as long
    /// as they are (the head tells the
    /// length and the fragments again), so the end always comes from YouTube.
    var from: Double, to: Double

    private typealias Buffer = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
    /// What is read is handed on as it is, each track by a task of its own.
    func write(_ out: URL) async throws {
        // As m4v whatever the name: into an mp4 AVFoundation puts no cover (tried).
        let made = out.deletingPathExtension().appendingPathExtension(picture == nil ? "m4a" : "m4v")
        try? FileManager.default.removeItem(at: made)  // one left by a broken try would stop it
        let w = try AVAssetWriter(outputURL: made, fileType: picture == nil ? .m4a : .m4v)
        w.shouldOptimizeForNetworkUse = true
        let start = CMTime(seconds: from, preferredTimescale: 90000)
        let end = CMTime(seconds: to, preferredTimescale: 90000)
        struct Track {
            var input: AVAssetWriterInput, reader: AVAssetReader?, output: AVAssetReaderTrackOutput?,
                base = CMTime.zero, rows: [(Double, Double, String)] = []
        }
        var all: [Track] = []
        func track(_ u: Source, _ kind: AVMediaType, _ lang: String? = nil, _ name: String? = nil, on: Bool = true)
            async throws -> AVAssetWriterInput
        {
            let a = AVURLAsset(url: u.file)
            let r = try AVAssetReader(asset: a)
            guard let t = try await a.loadTracks(withMediaType: kind).first,
                let form = try await t.load(.formatDescriptions).first
            else { throw Fault.odd() }
            r.timeRange = CMTimeRange(start: max(.zero, start - u.base), end: end - u.base)
            let i = AVAssetWriterInput(mediaType: kind, outputSettings: nil, sourceFormatHint: form)
            i.marksOutputTrackAsEnabled = on
            if let lang { i.extendedLanguageTag = lang }
            if let name { i.metadata = [Self.note(.quickTimeUserDataTrackName, name as NSString)] }
            guard w.canAdd(i) else { throw Fault.odd() }
            all.append(
                Track(
                    input: i, reader: r, output: AVAssetReaderTrackOutput(track: t, outputSettings: nil), base: u.base))
            return i
        }
        let video = if let picture { try await track(picture, .video) } else { nil as AVAssetWriterInput? }
        var heard: [AVAssetWriterInput] = []
        for (n, s) in sounds.enumerated() { heard.append(try await track(s.from, .audio, s.lang, s.name, on: n == 0)) }
        func text(_ kind: AVMediaType, _ rows: [(Double, Double, String)], _ lang: String) -> AVAssetWriterInput? {
            guard !rows.isEmpty, let form = Self.form(kind) else { return nil }
            let i = AVAssetWriterInput(mediaType: kind, outputSettings: nil, sourceFormatHint: form)
            i.marksOutputTrackAsEnabled = false
            i.extendedLanguageTag = lang
            guard w.canAdd(i) else { return nil }
            all.append(Track(input: i, reader: nil, output: nil, rows: rows))
            return i
        }
        var subs: [AVAssetWriterInput] = []
        if let video {
            subs = words.compactMap { text(.subtitle, Self.filled($0.cues, from, to), $0.lang) }
            let inside = chapters.enumerated().compactMap { n, c -> (Double, Double, String)? in
                let a = max(from, c.at)
                let b = min(to, n + 1 < chapters.count ? chapters[n + 1].at : to)
                return b > a ? (a, b, c.title.isEmpty ? clock(Int(c.at)) : c.title) : nil
            }
            let list = AVAssetTrack.AssociationType.chapterList.rawValue
            if inside.count > 1, let i = text(.text, inside, "en"),
                video.canAddTrackAssociation(withTrackOf: i, type: list)
            {
                video.addTrackAssociation(withTrackOf: i, type: list)
            }
        }
        w.metadata = notes
        try await withThrowingTaskGroup(of: Void.self) { g in
            var ways:
                [(AVAssetWriterInput.SampleBufferReceiver, AVAssetReaderOutput.Provider<Buffer>?, [Buffer], CMTime)] =
                    []
            for t in all {
                let into = w.inputReceiver(for: t.input)
                let from = t.reader.flatMap { r in t.output.map { r.outputProvider(for: $0) } }
                try t.reader?.start()
                let form = t.input.sourceFormatHint
                ways.append(
                    (into, from, t.rows.compactMap { r in form.flatMap { Self.sample(r.2, r.0, r.1, $0) } }, t.base))
            }
            // One of the sounds is heard, one of the subtitles or none is seen.
            if heard.count > 1 { w.add(AVAssetWriterInputGroup(inputs: heard, defaultInput: heard[0])) }
            if !subs.isEmpty { w.add(AVAssetWriterInputGroup(inputs: subs, defaultInput: nil)) }
            try w.start()
            w.startSession(atSourceTime: start)
            for way in ways {
                nonisolated(unsafe) let into = way.0
                nonisolated(unsafe) let from = way.1
                let rows = way.2
                let base = way.3  // each is used by its own task only
                g.addTask {
                    if let from {
                        while let b = try await from.next() {
                            try await into.append(base == .zero ? b : try Self.moved(b, base))
                        }
                    } else {
                        for b in rows { try await into.append(b) }
                    }
                    into.finish()
                }
            }
            do { try await g.waitForAll() } catch {
                w.cancelWriting()
                throw error
            }
        }
        w.endSession(atSourceTime: end)
        await w.finishWriting()
        if let e = w.error {
            try? FileManager.default.removeItem(at: made)
            throw e
        }
        if made != out {
            try? FileManager.default.removeItem(at: out)
            try FileManager.default.moveItem(at: made, to: out)
        }
    }
    private static func moved(_ b: Buffer, _ by: CMTime) throws -> Buffer {
        try b.withUnsafeSampleBuffer { s in
            // A copy with times of its own: nobody else has it.
            nonisolated(unsafe) let made = try CMSampleBuffer(
                copying: s,
                withNewTiming: try s.sampleTimingInfos().map { t in
                    var t = t
                    t.presentationTimeStamp = t.presentationTimeStamp + by
                    if t.decodeTimeStamp.isValid { t.decodeTimeStamp = t.decodeTimeStamp + by }
                    return t
                })
            return Buffer(unsafeBuffer: made)
        }
    }
    private var notes: [AVMetadataItem] {
        func add(_ i: AVMetadataIdentifier, _ s: String) -> AVMetadataItem? {
            s.isEmpty ? nil : Self.note(i, s as NSString)
        }
        return [
            add(.commonIdentifierTitle, facts.title), add(.commonIdentifierArtist, facts.channel),
            add(.iTunesMetadataDescription, facts.text), add(.iTunesMetadataReleaseDate, facts.date),
            add(.iTunesMetadataUserComment, facts.link),
            facts.cover.map { Self.note(.commonIdentifierArtwork, $0 as NSData) },
        ].compactMap(\.self)
    }
    private static func note(_ i: AVMetadataIdentifier, _ v: any NSCopying & NSObjectProtocol) -> AVMetadataItem {
        let m = AVMutableMetadataItem()
        m.identifier = i
        m.value = v
        m.extendedLanguageTag = "und"
        return m
    }

    // MARK: words as a track

    /// A track of words has no holes: between two lines stands an empty one.
    private static func filled(_ cues: [Cue], _ from: Double, _ to: Double) -> [(Double, Double, String)] {
        var out: [(Double, Double, String)] = []
        var at = from
        for c in cues {
            // Two that all but touch do touch: a line of no length between them stops the writer too.
            var a = max(at, c.from)
            let b = min(to, c.to)
            if a - at < 0.01 { a = at }
            guard b - a > 0.01 else { continue }
            if a > at { out.append((at, a, "")) }
            out.append((a, b, c.text))
            at = b
        }
        if !out.isEmpty, to - at > 0.01 { out.append((at, to, "")) }
        return out
    }
    private static func form(_ kind: AVMediaType) -> CMFormatDescription? {
        func color(_ n: Int, _ a: Int) -> [CFString: Any] {
            [
                kCMTextFormatDescriptionColor_Red: n, kCMTextFormatDescriptionColor_Green: n,
                kCMTextFormatDescriptionColor_Blue: n, kCMTextFormatDescriptionColor_Alpha: a,
            ]
        }
        let ext: [CFString: Any] = [
            kCMTextFormatDescriptionExtension_DisplayFlags: 0,
            kCMTextFormatDescriptionExtension_BackgroundColor: color(0, 0),
            kCMTextFormatDescriptionExtension_HorizontalJustification: 1,
            kCMTextFormatDescriptionExtension_VerticalJustification: -1,
            kCMTextFormatDescriptionExtension_DefaultTextBox: [
                kCMTextFormatDescriptionRect_Top: 0, kCMTextFormatDescriptionRect_Left: 0,
                kCMTextFormatDescriptionRect_Bottom: 0, kCMTextFormatDescriptionRect_Right: 0,
            ],
            kCMTextFormatDescriptionExtension_DefaultStyle: [
                kCMTextFormatDescriptionStyle_StartChar: 0, kCMTextFormatDescriptionStyle_EndChar: 0,
                kCMTextFormatDescriptionStyle_Font: 1, kCMTextFormatDescriptionStyle_FontFace: 0,
                kCMTextFormatDescriptionStyle_FontSize: 18,
                kCMTextFormatDescriptionStyle_ForegroundColor: color(255, 255),
            ] as [CFString: Any],
            kCMTextFormatDescriptionExtension_FontTable: ["1": "Sans-Serif"],
        ]
        var f: CMFormatDescription?
        CMFormatDescriptionCreate(
            allocator: nil, mediaType: kind == .subtitle ? kCMMediaType_Subtitle : kCMMediaType_Text,
            mediaSubType: kCMTextFormatType_3GText, extensions: ext as CFDictionary, formatDescriptionOut: &f)
        return f
    }
    /// The length in two bytes, then the words.
    private static func sample(_ s: String, _ from: Double, _ to: Double, _ f: CMFormatDescription) -> Buffer? {
        let u = Array(s.utf8.prefix(60000))
        let d = [UInt8(u.count >> 8), UInt8(u.count & 255)] + u
        var b: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: d.count, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: d.count, flags: 0, blockBufferOut: &b) == noErr, let b,
            CMBlockBufferReplaceDataBytes(with: d, blockBuffer: b, offsetIntoDestination: 0, dataLength: d.count)
                == noErr
        else { return nil }
        // In whole thousandths, so that one ends exactly where the next begins: a gap or an overlap of one tick stops
        // the writer (-16364).
        let a = Int64((from * 1000).rounded())
        let z = Int64((to * 1000).rounded())
        var t = CMSampleTimingInfo(
            duration: CMTime(value: z - a, timescale: 1000), presentationTimeStamp: CMTime(value: a, timescale: 1000),
            decodeTimeStamp: .invalid)
        var n = d.count
        var r: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: b, formatDescription: f, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &t, sampleSizeEntryCount: 1, sampleSizeArray: &n, sampleBufferOut: &r)
        guard let made = r else { return nil }
        r = nil
        return Buffer(unsafeBuffer: made)
    }
}

/// Where in a whole file each stretch of time lies: read off its index («sidx»), so that a part of a video is fetched
/// alone.
struct Index: Sendable {
    var rows: [(from: CMTime, to: CMTime, bytes: Range<Int>)] = []
    init?(_ d: Data, after: Int) {
        let b = [UInt8](d)
        func n(_ at: Int, _ len: Int) -> Int? {
            at + len <= b.count ? b[at..<(at + len)].reduce(0) { $0 << 8 | Int($1) } : nil
        }
        guard b.count > 32, String(decoding: b[4..<8], as: UTF8.self) == "sidx", let scale = n(16, 4), scale > 0 else {
            return nil
        }
        let long = b[8] == 1
        let p = long ? 36 : 28
        guard let gap = long ? n(28, 8) : n(24, 4), let count = n(p + 2, 2), count > 0 else { return nil }
        var at = after + gap
        var now = 0
        for i in 0..<count {
            guard let size = n(p + 4 + i * 12, 4), let time = n(p + 8 + i * 12, 4), size >> 31 == 0 else { return nil }
            func t(_ n: Int) -> CMTime { CMTime(value: CMTimeValue(n), timescale: CMTimeScale(scale)) }
            rows.append((t(now), t(now + time), at..<(at + size)))
            now += time
            at += size
        }
    }
    func stretch(_ from: Double, _ to: Double) -> (base: CMTime, bytes: Range<Int>)? {
        let r = rows.filter { $0.to.seconds > from && $0.from.seconds < to }
        guard let a = r.first, let b = r.last else { return nil }
        return (a.from, a.bytes.lowerBound..<b.bytes.upperBound)
    }
}
