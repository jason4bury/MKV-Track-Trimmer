# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Choosing tracks, Trimming, The file list and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.03] - 2026-12-26

### Changed
- The app's copy of the shared folder picker now matches the shared original word for word (a few notes in the code had been left out). Nothing works differently.

## [1.02] - 2026-12-26

### Changed
- If the app can't read the mkvmerge version, or can't tell what kind of drive a file is on (so it can't use the Recycle Bin for it), it now writes that in its log instead of saying nothing.
- Notes in the code now explain the other places where the app ignores a problem on purpose. Nothing else works differently.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: Install MKVToolNix with winget, Look again and Open log in Settings.

## [1.00] - 2026-12-22
First release.

### Added
- MKV files of a folder (and the folders inside it) or picked one by one, with track counts and the space trimming saves; search with Clear; Tick all and Untick all.
- Remove from list (button, Delete key or right-click; several at once, or all ticked): takes the entry off the list only, never the file. Remembered in settings so they stay off after a rescan or restart; Settings lists them with Put back and Put all back.
- Each file's tracks: type, language, codec and channels, name, size, and Default, Forced, Commentary and Original tags; "remove" on unticked tracks. Sizes past 2 GB are worked out without overflow.
- Quick keep chips for every file: English only (or the languages chosen in Settings), + Original language, Drop commentary (marked as commentary, or named so, misspellings included). Hand picks per file, with Use quick keep to undo them.
- Video always kept; at least one audio track always kept (with a warning); choose the default audio and subtitle track.
- "Keep X of Y tracks. New size ... (was ...)" for the chosen file; sizes as 64-bit numbers, so files over 2 GB and 4 GB add up right.
- Trim this file and Trim all ticked with mkvmerge (no re-encoding), a progress bar and Cancel; files with nothing to remove are skipped; free-space check.
- The new file is checked (read back by mkvmerge, right tracks, same length) before the original goes to the Recycle Bin, never deleted for good; Save as a new file instead (" (trimmed)"); originals kept where there's no Recycle Bin.
- Finds MKVToolNix by itself, with an Install button (winget) when it's missing.
- Settings (stays open after Save), Help, About, log, Light / Dark / same as Windows, moss look and icon.