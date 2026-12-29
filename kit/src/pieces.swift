import CoreMedia
import Foundation
// A song or a film lies at YouTube as one fragmented MP4 whose length AVFoundation reads twice over (Kaset's finding).
// Its index («sidx») tells the pieces; told as an HLS list of them, it plays right.

/// Where in the file each stretch of time lies.
struct Index: Sendable {
    var rows: [(from: CMTime, to: CMTime, bytes: Range<Int>)] = []

    /// `after`: where the first piece begins, right behind the index.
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
        var time = 0
        for i in 0..<count {
            guard let size = n(p + 4 + i * 12, 4), let ticks = n(p + 8 + i * 12, 4), size >> 31 == 0 else { return nil }
            let from = CMTime(value: CMTimeValue(time), timescale: CMTimeScale(scale))
            time += ticks
            rows.append((from, CMTime(value: CMTimeValue(time), timescale: CMTimeScale(scale)), at..<(at + size)))
            at += size
        }
    }
    /// The pieces that hold this part of it.
    func stretch(_ from: Double, _ to: Double) -> (base: CMTime, bytes: Range<Int>)? {
        let r = rows.filter { $0.to.seconds > from && $0.from.seconds < to }
        guard let a = r.first, let b = r.last else { return nil }
        return (a.from, a.bytes.lowerBound..<b.bytes.upperBound)
    }
}

enum Pieces {
    /// The file as an HLS list, and its true length. `head`: how many bytes stand before the index.
    static func list(_ url: URL, head: Int, index: Data, after: Int) -> (String, Double)? {
        guard let index = Index(index, after: after), let end = index.rows.last?.to.seconds else { return nil }
        let u = url.absoluteString
        let long = index.rows.map { ($0.to - $0.from).seconds }
        var out = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:\(Int(max(1, long.max() ?? 1).rounded(.up)))
            #EXT-X-PLAYLIST-TYPE:VOD
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-MAP:URI="\(u)",BYTERANGE="\(head)@0"

            """
        for (row, s) in zip(index.rows, long) {
            out += "#EXTINF:\(String(format: "%.5f", s)),\n#EXT-X-BYTERANGE:\(row.bytes.count)@"
            out += "\(row.bytes.lowerBound)\n\(u)\n"
        }
        return (out + "#EXT-X-ENDLIST\n", end)
    }
}
