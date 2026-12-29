# AGENTS.md: Vidimus

A YouTube player for macOS 27 in Swift 6 and SwiftUI, with no web page in it but one (below) and no Xcode project: `./build` compiles everything with `swiftc`. Unofficial, not affiliated with Google.

## Where things are

- `kit/`: what Vidimus shares with [Canticum](https://github.com/geragarazagh/canticum), the same files in both; a change goes into both. `nav.swift` tabs, back and forward; `windows.swift`; `shell.swift` keys, mouse, menus; `parts.swift` motion, zoom, the strip of tabs, buttons, the picture viewer; `reading.swift` text with links; `accounts.swift` the accounts and Google's sign-in; `solver.swift` with `kit/solver` (yt-dlp's) the two puzzles that lock YouTube's whole files; `updates.swift` Sparkle.
- `src/api.swift`: every request to YouTube. `media.swift`: its HLS list rewritten for AVPlayer. A guest is asked first; refused, the files a signed-in television is given are put into such a list (`lent`), and only without those, as for a stream that is on, YouTube's own page plays (`site.swift`). `player.swift`: playing, subtitles, sponsors. `over.swift`: what lies over the video (SponsorBlock, Apple's translation). `site.swift`: the second way to the picture, YouTube's own page in a web view, taken only when a guest is refused.
- `library.swift`: `Store`, what is one for all windows, and `Library`, one window. `views.swift`, `watch.swift`, `channel.swift`, `sidebar.swift`, `settings.swift`, `download.swift`: the window. `shelf.swift` and `mux.swift`: downloads. `markdown.swift`, `record.swift`: files of text. `control.swift`: `vidimus-cli`.
- `choice.swift`: the settings, and where the app keeps what it knows.

## Build

- `./build` needs Xcode 27 and signs ad hoc; an ad hoc copy has a new signature every time, so macOS asks for the Keychain again after each build. `SIGN_ID` names a Developer ID.
- `CHECK=FILE.swift ./build` puts in a file with `enum Stub { static func answer(_ end: String, _ body: [String: Any]) -> J?; static let folder: String? }` that answers in place of an account; `VIDIMUS_HOME=FOLDER` gives the app a folder of its own, where the sign-ins lie as files and the real ones are not touched.

## What must stay true

- The picture is asked for as a guest, the lists, likes and comments through the account whose list was opened last: an account is touched as little as may be.
- Google shuts an address out after some forty guest searches in an hour, or a morning of tests that play: test playing seldom, and from a file.
- Nothing plays by itself. A list is read further only when it is scrolled to its end.
- The cookies of an account live in the Keychain and in the web view's memory, nowhere else; no page is opened with them but `site.swift`'s, which writes back what Google renews.
- Nothing about the person goes anywhere but to Google and, as four characters of a hash of the video's id, to SponsorBlock.
- When YouTube changes, the error names the line that did not understand it («changed at api.swift:…»); yt-dlp usually has the new form first, and the solver's two files are its.
