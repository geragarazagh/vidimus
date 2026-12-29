import Foundation
@preconcurrency import JavaScriptCore

/// The addresses of YouTube's whole files (a song for a signed-in listener, a video above 1080p for a download) are
/// locked by two puzzles whose answers are computed by YouTube's own player script
/// («n» and the signature). The solver of yt-dlp (folder solver) finds those two functions in the script; here they are
/// run.
/// The script has no way out of its JSContext: no files, no network.
final class Solver: @unchecked Sendable {  // @unchecked: the context is touched on its own queue only
    let stamp: Int  // the player's «signatureTimestamp»: YouTube is told which player will solve
    let made = Date.now
    private let context: JSContext
    private let queue = DispatchQueue(label: "solver")

    /// 0.3 s, thanks to the allow-jit entitlement (1.9 s without).
    /// `form`: which build of the player; a client answered by the numbers of one is refused with another's.
    static func make(_ form: String = "player_ias", _ fetch: @Sendable (URL) async throws -> Data) async throws
        -> Solver
    {
        guard let api = URL(string: "https://www.youtube.com/iframe_api") else { throw Fault.odd() }
        let frame = String(decoding: try await fetch(api), as: UTF8.self)
        guard let id = frame.firstMatch(of: #/player\\?/([0-9a-f]{8})/#)?.1,
            let base = URL(string: "https://www.youtube.com/s/player/\(id)/\(form).vflset/en_US/base.js")
        else { throw Fault.odd() }
        let script = String(decoding: try await fetch(base), as: UTF8.self)
        guard
            let stamp = script.firstMatch(of: #/(?:signatureTimestamp|sts)\s*:\s*([0-9]{5,8})/#).flatMap({ Int($0.1) })
        else { throw Fault.odd() }
        return try await withCheckedThrowingContinuation { c in
            // The parser goes deep: a thread of its own with room for it.
            let t = Thread {
                if let x = Self.ready(script) {
                    c.resume(returning: Solver(stamp, x))
                } else {
                    c.resume(throwing: Fault.odd())
                }
            }
            t.stackSize = 64 << 20
            t.start()
        }
    }
    private init(_ s: Int, _ c: JSContext) {
        stamp = s
        context = c
    }

    private static func ready(_ script: String) -> JSContext? {
        func part(_ n: String) -> String? {
            Bundle.main.url(forResource: n, withExtension: "js", subdirectory: "solver").flatMap {
                try? String(contentsOf: $0, encoding: .utf8)
            }
        }
        guard let c = JSContext(), let lib = part("lib.min"), let core = part("core.min") else { return nil }
        c.evaluateScript(lib)
        c.evaluateScript(
            "function require(n) { return (lib?.lib ?? lib)[n] }; if (typeof structuredClone !== 'function') globalThis.structuredClone = x => JSON.parse(JSON.stringify(x))"
        )
        c.evaluateScript(core)
        c.setObject(script, forKeyedSubscript: "PLAYER" as NSString)
        c.evaluateScript(
            "var FOUND = {n: null, sig: null}; Function('_result', jsc.default({type: 'player', player: PLAYER, requests: [], output_preprocessed: true}).preprocessed_player)(FOUND); PLAYER = null"
        )
        return c.evaluateScript("!!(FOUND.n && FOUND.sig)")?.toBool() == true ? c : nil
    }
    func solve(_ kind: String, _ s: String) async -> String? {
        await withCheckedContinuation { c in
            queue.async { [context] in
                let r = context.objectForKeyedSubscript("FOUND")?.objectForKeyedSubscript(kind)?.call(withArguments: [s]
                )
                c.resume(returning: r?.isString == true && r?.toString() != s ? r?.toString() : nil)
            }
        }
    }
}

/// YouTube keeps a song as one fragmented MP4 whose length AVFoundation reads twice over (Kaset's finding); told as an
/// HLS list of its
/// own pieces, cut by the file's index («sidx»), it plays right.
enum Pieces {
    static func list(_ url: URL, head: Int, index: Data, after: Int) -> (String, Double)? {
        let b = [UInt8](index)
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
        var rows = ""
        var most = 1.0
        var whole = 0.0
        for i in 0..<count {
            guard let size = n(p + 4 + i * 12, 4), let time = n(p + 8 + i * 12, 4), size >> 31 == 0 else { return nil }
            let s = Double(time) / Double(scale)
            most = max(most, s)
            whole += s
            rows += "#EXTINF:\(String(format: "%.5f", s)),\n#EXT-X-BYTERANGE:\(size)@\(at)\n\(url.absoluteString)\n"
            at += size
        }
        return (
            "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int(most.rounded(.up)))\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"\(url.absoluteString)\",BYTERANGE=\"\(head)@0\"\n\(rows)#EXT-X-ENDLIST\n",
            whole
        )
    }
}
