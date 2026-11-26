<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Headroom icon">

<h1>Headroom</h1>

<p><strong>Find the hundreds of gigabytes your dev tools quietly left behind, and get them back without breaking anything.</strong></p>

<p>A free, native Mac app for people who write code.</p>

<p>
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111111?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-native-111111">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-100%25-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-0d7f72"></a>
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/overview-light.jpg">
  <img src="docs/screenshots/overview-dark.jpg" width="820" alt="Headroom's overview: 74 GB available on a 994 GB disk, and a treemap of 216 GB found in Xcode, project folders, package caches, Android, databases, Docker and AI tools.">
</picture>

</div>

---

## The 13 GB morning

My MacBook has a 1 TB drive. One morning it had 13 GB free.

I don't keep films on it. It's code, and the stuff code leaves behind. So I went digging, and this is what I found:

| What | How much |
|---|---|
| Old test databases in a Postgres server I'd forgotten was installed | **133 GB** |
| npm, pnpm, Yarn, Homebrew, CocoaPods, Gradle and uv caches, plus Xcode DerivedData | **~80 GB** |
| iOS simulators I'd never open again | **68 GB** |
| Android emulators and SDKs (two SDKs, as it turned out) | **54 GB** |
| Claude Code transcripts | **45 GB** |
| Cursor's workspace data | **35 GB** |
| `node_modules`, spread across a hundred projects | **~25 GB** |

Then the strangest part: I deleted things and the free space **didn't move**. macOS had a pending system update, and its snapshots were holding on to every file I deleted.

By the end I was back to 251 GB free. It took an afternoon of `du -sh`, `tmutil`, `xcrun simctl` and `psql`, and being very careful not to drop the wrong database.

Headroom is that afternoon turned into an app, minus the part where you're nervous.

## What it looks at

**Disk & snapshots.** Used, free and *purgeable* space, plus every local APFS snapshot. If a `com.apple.os.update` snapshot is why deleting files frees nothing, Headroom says so in plain English and shows you the fix.

**Package caches.** npm, pnpm, Yarn, Bun, Homebrew, CocoaPods, uv, pip, Gradle, Go, Cargo, Playwright, Electron and more. Where a tool has its own clean command (`pnpm store prune`, `brew cleanup --prune=all`, `uv cache clean`…), Headroom runs that instead of deleting folders behind the tool's back.

**Project junk.** Walks your project folders for `node_modules`, `Pods`, Android and Xcode `build` folders, `.next`, `.turbo`, `dist`, Rust `target`, `.venv` and friends. It only counts a folder when the evidence is next to it: `dist` needs a `package.json`, `target` needs a `Cargo.toml`, `Pods` needs a `Podfile`. Projects are sorted by **when you last touched them**, so the ones you abandoned in March stand out.

<img src="docs/screenshots/projects-dark.jpg" width="820" alt="Project Junk: seven projects grouped by repo with last-activity dates. fieldnotes-mobile, untouched for seven months, is expanded to show ios/build, android/app/build, node_modules and ios/Pods, all selected, with a Review & clean 14.82 GB button.">

**Xcode & simulators.** DerivedData (flagged when the project it belonged to is gone), archives, device support, simulator devices and runtimes, straight from `xcrun simctl`. Booted simulators can't be selected. Simulators you've given a custom name ("App Store 6.9", "Client demo") are flagged *probably in use*, because you named them for a reason.

**Android.** Emulators, system images, NDKs, build tools and platforms, across every SDK on the Mac. It also spots the same NDK installed twice in two SDKs, which is more common than you'd think.

**Local databases.** Postgres, MySQL and Redis from Homebrew, DBngin, Postgres.app and Docker, with every database's size and last-modified date.

**Docker.** Images, containers, volumes and build cache, as `docker system df` reports them.

**AI & editor data.** Claude Code transcripts per project, Cursor and VS Code workspace storage (flagged when the folder no longer exists), Hugging Face models. It shows the sizes but never selects any of it for you. That's your history.

**Dev environment.** Node (nvm, fnm, Volta), Python (uv, pyenv), Ruby, Java, Xcode, Android SDK, Go, Rust and more. Plus everything listening on a port, which project it's running from, and how long it's been up. The `vite` server from three days ago gets a polite *forgotten?* and a Stop button.

<img src="docs/screenshots/devenv-dark.jpg" width="820" alt="Dev Environment: runtime cards for Node, Python, Ruby, Java, Xcode, Android SDK, Go, Rust and Docker, and a list of listening ports with Open and Stop buttons. Two dev servers are flagged as running for over a day.">

## Why you can trust it with a delete button

Disk cleaners have a reputation, and they earned it. Headroom is built the other way round.

- **Scanning only reads.** Nothing changes until you've seen a list.
- **You see every path, size and command before anything happens.** No "clean up 40 GB?" with a single button.
- **Trash first.** Folders go to the Trash and can be put back. Permanent delete is a checkbox you tick each time.
- **The tool's own command wins.** If `pnpm`, `brew`, `simctl`, `sdkmanager`, `docker` or `go` can clean it, they do.
- **A guard that can't be talked past.** Your home folder, `~/Library`, `Desktop`, `Documents`, your project roots themselves, and anything outside your home are refused at the lowest level, whatever a scanner asks for. Symlinks don't get around it either.
- **Databases are dropped only when they're unmistakable.** The server has to be running, and it has to report (`SHOW data_directory`) the exact folder Headroom scanned. Then you type the database's name. This matters more than it sounds: I had stopped servers configured for the same port as my live one, and a stale `postmaster.pid` would happily have pointed a careless tool at the wrong server. System databases are never offered.
- **No sudo. Nothing on a schedule.** The weekly reminder opens the app and scans. It never deletes.
- **Everything is logged** to `~/Library/Application Support/Headroom/history.jsonl`.

<img src="docs/screenshots/confirm-dark.jpg" width="820" alt="The review sheet: six folders listed with their full paths and sizes, each marked Trash, a 'Delete permanently' checkbox left unticked, and a Clean up 21.52 GB button.">

## Lives in your menu bar

Free space sits in the menu bar. Headroom can nudge you weekly, warn you when space drops below a limit you choose, and open at login. All optional.

## Install

Build it yourself (takes about a minute):

```bash
git clone https://github.com/vamsijanaki/headroom.git
cd headroom
./scripts/build-app.sh
open build/Headroom.app
```

You need macOS 26 or later on Apple silicon, and Xcode 26 or later (or the Swift 6 toolchain).

Or grab the zip from [Releases](https://github.com/vamsijanaki/headroom/releases). It's ad-hoc signed, not notarized, so the first time macOS will refuse to open it: go to **System Settings › Privacy & Security** and click **Open Anyway**.

### Command line

There's a read-only report too, handy over SSH or in a script:

```bash
swift run headroom-cli              # everything
swift run headroom-cli caches xcode # just some sections
```

## How it's built

- Pure SwiftUI and Swift 6, no dependencies. `HeadroomCore` holds the scanners and the cleaner; the app is a thin layer on top.
- Sizes come from `du`, run in parallel, one process per folder, so hard-linked pnpm stores aren't counted twice. Every scan is cancellable.
- Tools are run directly, never through a shell string, with a PATH built from your login shell plus Homebrew, nvm, rbenv, uv, cargo and the Android command-line tools (GUI apps don't get your terminal's PATH).
- `swift test` covers the safety guard, the folder classifier, Trash and delete on throwaway fixtures, and a real `DROP DATABASE` against a throwaway Postgres cluster it creates on a private socket. It also checks that the drop is refused when the data folder doesn't match.
- `Headroom --demo` loads made-up data, which is how the screenshots above were taken.

## Ideas welcome

Missing a cache you know about? A tool whose clean command Headroom should prefer? Open an issue, or a PR. The scanners are small and easy to add to.

## License

MIT. Made by [Pitby](https://pitby.com), a small software studio, because we needed it.
