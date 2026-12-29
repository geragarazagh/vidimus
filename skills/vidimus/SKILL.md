---
name: vidimus
description: "Drives Vidimus, a YouTube player for Mac, via vidimus-cli: opens links, lists, channels and searches, plays and steers a video, downloads videos, sound, subtitles or covers, and saves a video with its description, transcript and comments as Markdown. Use when the user asks to play, find or download something on YouTube on a Mac that has Vidimus, or to read a video's transcript or comments."
license: MIT
compatibility: "Apple silicon Mac with Vidimus installed (/Applications/Vidimus.app)."
---

# Vidimus

`vidimus-cli --help` lists every command: read it before one that is not below.

## Locate the CLI

Use the first that exits 0:

```sh
vidimus-cli --version
/Applications/Vidimus.app/Contents/MacOS/Vidimus --version
```

If neither works, tell the user Vidimus is not installed and stop. All commands but `markdown`, `--help` and `--version` need the app open: `open -g -a Vidimus`.

## Read a video

```sh
vidimus-cli markdown LINK…        # prints the path of a file per video: description, transcript, comments; exit 1 and a line on stderr when a part did not come
vidimus-cli markdown-folder PATH  # where they go; without PATH prints the folder
```

## Find and play

```sh
vidimus-cli open LINK             # a video, a stream, a channel, a playlist
vidimus-cli search WORDS          # then:
vidimus-cli rows                  # number, id, length, title, channel, info
vidimus-cli play NUMBER           # opens that row; it waits on its first picture
vidimus-cli toggle                # plays, pauses
vidimus-cli status                # what is shown and what plays, as JSON
```

A list takes a second or two: read `status` until `loading` is false before `rows`.

## Download

```sh
vidimus-cli download ID [HEIGHT|audio|subtitles|cover] [FROM-TO]   # seconds
vidimus-cli files                                                  # what is on the disk, what is on its way
```

## Limits

- Google shuts out an address that searches as a guest some forty times in an hour. Do not search in a loop.
- `undo`, `redo` and `notifications` (YouTube then counts all of them as seen) change the account: only when the user asked for it. Likes, playlists and comments have no command.
