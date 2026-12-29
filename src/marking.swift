import SwiftUI

extension Library {
    // MARK: marked videos, links, Markdown

    /// ⌘ and Shift as in a list of Finder's (read off it in macOS 27, 2026-12-26): ⌘ puts one in or out, while
    /// something is marked; with nothing marked ⌘ opens a tab, as in Safari; Shift takes all from the last one pressed
    /// to this one, and a second Shift draws the same stretch longer or shorter; what else is marked stays. With
    /// nothing marked Shift marks the one alone, where Finder would begin from the top of the list.
    func pick(_ v: Video) {
        if picked.contains(v.id) { picked.remove(v.id) } else { picked.insert(v.id) }
        lastPick = v.id
        reach = nil
        stretch = []
    }
    func pick(upTo v: Video) {
        reach = nil
        let all = listed.compactMap(\.video?.id)
        guard !picked.isEmpty, let to = all.firstIndex(of: v.id),
            let from = lastPick.flatMap({ all.firstIndex(of: $0) })
        else {
            picked = [v.id]
            lastPick = v.id
            stretch = []
            return
        }
        let new = Set(all[min(from, to)...max(from, to)])
        picked = picked.subtracting(stretch).union(new)
        stretch = new
    }
    struct Reach: Equatable { var id: String, turn: Int }
    /// The arrows go from one video to the next and mark it, with Shift more of them, as in Finder; Return opens the
    /// one marked.
    func walk(_ code: Int, _ shift: Bool) -> Bool {
        let all = listed.compactMap(\.video).filter { $0.tall != true }
        guard !all.isEmpty else { return false }  // Shorts are not marked
        if code == 36 || code == 76 {
            guard !shift, picked.count == 1, let v = all.first(where: { picked.contains($0.id) }) else { return false }
            watch(v)
            return true
        }
        guard let d = [123: -1, 124: 1, 125: across, 126: -across][code], across > 1 || code > 124 else { return false }
        let to: Video
        if let at = (reach ?? lastPick ?? picked.first).flatMap({ i in
            picked.contains(i) ? all.firstIndex { $0.id == i } : nil
        }) {
            // A last row shorter than the others is reached all the same.
            to =
                all[
                    all.indices.contains(at + d)
                        ? at + d : d > 1 && at / across < (all.count - 1) / across ? all.count - 1 : at]
        } else {
            to = all.first { visible.contains($0.id) } ?? all[0]
        }
        if shift {
            pick(upTo: to)
        } else {
            picked = [to.id]
            lastPick = to.id
            stretch = []
        }
        reach = to.id
        if !visible.contains(to.id) { reached = Reach(id: to.id, turn: reached.turn + 1) }
        return true
    }
    func pickAll() { picked = Set(listed.compactMap(\.video?.id)) }
    var marked: [Video] {
        let p = picked
        return p.isEmpty ? [] : listed.compactMap(\.video).filter { p.contains($0.id) }
    }
    func copy(_ v: [Video]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(v.map { "https://youtu.be/\($0.id)" }.joined(separator: "\n"), forType: .string)
    }
    func told(_ s: String) { Word.shared.say(s) }
    func markdown(_ v: [Video]) { Notes.shared.markdown(v, of: screen) }
}
