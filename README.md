<p align="center">
  <img src="assets/MKV-Track-Trimmer.png" alt="MKV Track Trimmer icon" width="128">
</p>

# MKV Track Trimmer

Take unwanted audio and subtitle tracks out of MKV files, without re-encoding.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/MKV-Track-Trimmer)

## ✨ Features

MKV Track Trimmer is a PowerShell/WPF tool for removing the audio and subtitle tracks you never use (dubbed languages, commentaries, foreign subtitles) from MKV films and episodes. The tracks you keep are copied exactly as they are with mkvmerge from the free MKVToolNix, so nothing is re-encoded and nothing loses quality.

- **A folder at a time**: lists every MKV in a folder (and the folders inside it), with each file's track count and how much space trimming saves. Add files... adds single files.
- **Every track at a glance**: type, language, codec and channels (5.1, stereo), name, size, and the Forced, Commentary and Original tags.
- **Quick keep chips**: *English only* (or the languages you choose in Settings), *+ Original language* (the film's own audio too) and *Drop commentary* pick the tracks in every file at once. Untick or tick tracks by hand for any file.
- **Safe**: video is always kept, and so is at least one audio track. You choose which kept audio (and subtitle) track is the default.
- **Trim this file or Trim all ticked**, with a progress bar and Cancel. Files with nothing to remove are skipped.
- **Checked before anything is replaced**: the new file is written beside the original, mkvmerge must read it back with the right tracks and the same length, and only then does the original go to the **Recycle Bin** (never deleted for good). Or keep the original and save "name (trimmed).mkv".
- **Remove from list**: take files you don't want to trim off the list (button, Delete key or right-click; several at once, or all ticked). Only the list entry goes: the file itself is never touched. They stay off the list after the folder is read again or a restart, until you put them back in Settings.
- **Handles big files**: sizes are worked out as 64-bit numbers, so 4 GB, 40 GB and bigger films add up correctly. There's a free-space check first.
- **MKVToolNix found by itself**, or an Install button that runs winget.
- Light, dark or the same as Windows, a slim scroll bar, a log of every trim, Help and About.

## 🖼️ Screenshots

![MKV Track Trimmer main window](docs/screenshots/main-window-light.png)

![MKV Track Trimmer in the dark look](docs/screenshots/main-window-dark.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [MKVToolNix](https://mkvtoolnix.download/) (free) for mkvmerge. The app finds it in the usual places, and offers to install it with winget (package `MoritzBunkus.MKVToolNix`) if it's missing.

## 📦 Installation

1. Download `MKV-Track-Trimmer-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **MKV Track Trimmer.cmd** in the unzipped folder. It makes a **MKV Track Trimmer** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start MKV Track Trimmer.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\MKV Track Trimmer v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\MKV Track Trimmer.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

### Tests

`tools\Test-Engine.ps1` makes small made-up MKVs with ffmpeg in `%TEMP%` (several audio and subtitle languages) and checks reading, Quick keep, size maths past 4 GB, trimming, the Recycle Bin, Save as a new file, a drive with no Recycle Bin, Cancel, a missing mkvmerge and the remembered Remove from list. `tools\Run-StartTest.ps1` runs the app itself on made-up files in the light and dark looks. Neither touches real films.

## 🚀 Usage

1. Start MKV Track Trimmer (the shortcut, the Start menu, or **MKV Track Trimmer.cmd**).
2. Click **Folder...** and pick a folder of MKV files (or type one in the box and press Enter, or click **Add files...**).
3. Set the **Quick keep** chips. Files with something to remove are ticked, with the space they save.
4. Click a file to check its tracks on the right. Tick or untick tracks, and click **Make default** on the track players should start with.
5. Click **Trim this file**, or **Trim all ticked**. The bar shows how far it has got; **Cancel** stops it and leaves the file as it was.

Press F1 in the app for the full Help.

## ⚙️ Configuration

**Where settings live:** everything MKV Track Trimmer stores (settings and the log) is in `%APPDATA%\MKV Track Trimmer\`. It stays on your PC and is never inside the repo or the `Builds\` folder. It starts with no folder chosen.

**Settings** has: where mkvmerge is (found by itself, or pick it, or Install), the languages *English only* keeps, look in the folders inside the folder, *Save as a new file instead*, the files removed from the list (*Put back* or *Put all back*), the look (Light, Dark or the same as Windows), and the log. Settings stays open after Save.

Files on a network drive or USB stick have no Recycle Bin, so there the original is always kept and the trimmed copy is saved as "name (trimmed).mkv".

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

MKVToolNix is a separate free program by Moritz Bunkus; MKV Track Trimmer runs it but doesn't include it.

Created by Jason Rhodes, built with Claude (Anthropic).