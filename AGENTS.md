# AGENTS.md: Vidimus

A YouTube player for macOS 27 in Swift 6 and SwiftUI, with no web page in it but two, Google’s sign-in and YouTube’s own player (below), and no Xcode project: `./build` compiles everything with `swiftc`. Unofficial, not affiliated with Google.

## Where things are

- `kit/src`: what Vidimus shares with [Canticum](https://github.com/geragarazagh/canticum), the same files in both; a change goes into both. `host.swift` says what the kit asks of an app, and the compiler tells what one lacks. `nav.swift` tabs, back and forward; `windows.swift`; `shell.swift` keys, mouse, menus, the quit; `parts.swift` motion, zoom, the strip of tabs, buttons, the picture viewer; `reading.swift`, `textmenu.swift` text with links; `words.swift` pictures and files asked for without an account, a word for a moment.
- In the kit too: `google.swift`, one question to YouTube, its signature and everything that can go wrong with it (`Fault`), its JSON (`J`); `session.swift` the accounts and their sign-ins in the Keychain, `signin.swift` Google's own page in a window, `account.swift` the picture at the top right; `solver.swift` with `kit/solver` (yt-dlp's), the two puzzles that lock YouTube's whole files, `pieces.swift` such a file as a list of its pieces; `changes.swift` what is changed at YouTube, one after another; `disk.swift` files and settings; `port.swift` the way from a terminal to the open app; `updates.swift` Sparkle.
- `src/api.swift`: what is asked of YouTube and how the answers are read. A guest is asked first for a video; refused, the files a signed-in television is given are put into a list of pieces (`lent`), and only without those, as for a stream that is on, YouTube's own page plays (`site.swift`). `media.swift`: YouTube's HLS list rewritten for AVPlayer. `player.swift`: playing, subtitles, sponsors. `over.swift`: what lies over the video (SponsorBlock, Apple's translation).
- `store.swift`: what is one for all windows: the accounts, what each has, the lists (`feed.swift`) and how they are read. `editing.swift`: every change of them, with its undo. `saving.swift`: videos into Markdown files (`markdown.swift` writes one), playlists read to their end.
- `library.swift`: one window: what it shows. `tabs.swift` its tabs and the list a video was opened from; `links.swift` addresses and searches; `marking.swift` videos marked; `acting.swift` who acts, likes, playlists.
- `watching.swift`: what stands around the open video, comments and chapters; `chat.swift` a stream's chat, `record.swift` its file.
- `views.swift`, `watch.swift`, `channel.swift`, `sidebar.swift`, `settings.swift`, `download.swift`: what is seen. `main.swift` the menus, `keys.swift` the shortcuts. `shelf.swift` and `mux.swift`: downloads. `control.swift`: `vidimus-cli`.
- `choice.swift`: the settings, and where the app keeps what it knows.

## Build

- `./build` needs Xcode 27 and signs ad hoc; an ad hoc copy has a new signature every time, so macOS asks for the Keychain again after each build. `SIGN_ID` names a Developer ID.
- `CHECK=FILE.swift ./build` puts in a file with `enum Stub { static func answer(_ end: String, _ body: [String: Any]) -> J?; static let folder: String? }` that answers in place of an account; `VIDIMUS_HOME=FOLDER` gives the app a folder of its own, where the sign-ins lie as files and the real ones are not touched.

## What must stay true

- The picture is asked for as a guest, the lists, likes and comments through the account whose list was opened last, search and channels through an account where there is one.
- Google shuts an address out after some forty guest searches in an hour, or a morning of tests that play: test playing seldom, and from a file.
- Nothing plays by itself; only what was playing when the line broke goes on when it is back within three minutes. A list is read further when it is scrolled to its end, or when the words looked for in it are not among what has come.
- The cookies of an account live in the Keychain and in the web view's memory, nowhere else; no page is opened with them but `site.swift`'s, which writes back what Google renews.
- Nothing about the person goes anywhere but to Google and, as four characters of a hash of the video's id, to SponsorBlock.
- When YouTube changes, the error names the line that did not understand it («changed at api.swift:…»); yt-dlp usually has the new form first, and the solver's two files are its.
- A file the app keeps is read and written by `Disk` alone. A new field of a kept type is optional, or the older file cannot be read (a default of its own does not help: Swift asks for the key all the same); one that cannot be read is put aside as NAME.damaged.json before it is written anew.
- What is changed at YouTube goes through `changes`, with what takes it off the screen again: never by a task of its own, or two quick presses may arrive the other way round.
- `swift-format` with `.swift-format` before a commit.
