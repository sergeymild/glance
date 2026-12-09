# Glance

A native macOS git client for looking at work: what changed in the working copy, what is in the history, what a diff looks like. It is a fast replacement for GitHub Desktop when you review code rather than commit it.

The core is written in Rust (gix for reads, the system `git` for checkout, fetch, pull and push) and the UI is SwiftUI.

![Changes tab, dark](docs/screenshots/changes-dark.png)

![History tab, dark](docs/screenshots/history-dark.png)

![Changes tab, light](docs/screenshots/changes-light.png)

## Why

- Fast. Startup, opening a repository and showing its changes are measured and held to budgets (see [Performance budgets](#performance-budgets)). Large repositories with thousands of changed files stay responsive.
- Native. Real macOS controls, a Liquid Glass toolbar, system appearance, no web view.
- Small. The app is about 50 MB on disk, against 1.1 GB for GitHub Desktop, and it uses about a third of the memory.
- Live. The Changes tab follows the working copy through FSEvents; no manual refresh needed.

## Features

- Changes tab: working copy against HEAD, updated live.
- History tab: commit list, per-commit file list and diffs.
- Diffs with tree-sitter syntax highlighting, word-level change marks inside modified lines and context expansion.
- Status filter on every changed files list.
- Branches: switch and check out branches with ahead/behind counts.
- Worktrees: switch between linked worktrees of a repository.
- Nested repositories ("Module") shown next to the parent.
- Fetch, pull and push with GitHub Desktop-like states.
- Repository picker with import from GitHub Desktop.
- `glance://` links to open a repository from other tools.

## Glance vs GitHub Desktop

### Performance

Measured on an Apple M5 Max, macOS 27.2.1, Glance 0.1.0 against GitHub Desktop 3.7.2 (official arm64 build, fresh profile). Warm runs: timings are medians of 7 launches (14 for History), memory and CPU medians of 3. Two repositories: a generated one with 5,000 commits and 4,001 changed files, and a clone of [git/git](https://github.com/git/git) (83,252 commits) with 50 edited files. Times are counted from process start; Desktop was timed through its DevTools protocol by polling the rendered DOM, Glance from its own log. For "select a commit", Glance was launched straight onto the commit (no click), Desktop got a synthetic click in its DOM; Desktop also ran its usual background fetch and had the DevTools port open during the runs.

| | Glance | GitHub Desktop |
|---|---|---|
| Launch to Changes list, 4,001 changed files | 302 ms | 670 ms |
| Launch to Changes list, git/git | 302 ms | 647 ms |
| Launch to History list, git/git | 278 ms | ~670 ms |
| Select a commit to see its diff | 83–87 ms | 251–254 ms |
| Memory, all processes (RSS) | 176–207 MB, 1 process | 512–559 MB, 4 processes |
| Memory footprint | 73–120 MB | 213–269 MB |
| CPU when idle in the background | 0.1 % | 0.6–0.9 % |
| App size | 50 MB | 1.1 GB |
| Download | 14 MB DMG | 556 MB zip |

Desktop prefetches history while it shows Changes, so switching to its History tab after launch is fast (20–80 ms); the row above counts until the commits are first on screen. It does much more than Glance (committing, pull requests, Copilot), so this compares the common path: opening a repository and reading changes and history.

### Features

| | Glance | GitHub Desktop |
|---|---|---|
| Changes (working copy vs HEAD) | ✓ | ✓ |
| Changes list updates | as files change (FSEvents) | when the window gets focus |
| Open a repository from other tools | `glance://` link | `github` CLI |
| History and commit diffs | ✓ | ✓ |
| Syntax highlighting in diffs | ✓ | ✓ |
| Context expansion in diffs | ✓ | ✓ |
| Switch / check out branches | ✓ | ✓ |
| Fetch, pull, push | ✓ | ✓ |
| Switch worktrees | ✓ | ✓ |
| Create, rename, delete worktrees | — | ✓ |
| Nested repositories | ✓ | — |
| Commit | — | ✓ |
| Stage / unstage, partial staging | — | ✓ |
| Discard changes | — | ✓ |
| Stash | — | ✓ |
| Create, rename, delete branches | — | ✓ |
| Force push | — | ✓ |
| Merge, rebase | — | ✓ |
| Conflict resolution | — | ✓ |
| GitHub pull requests | — | ✓ |
| Intel Macs | — | ✓ |
| macOS before 26 | — | ✓ |
| Windows | — | ✓ |

## What Glance doesn't do

- Commit, stage, unstage or discard changes.
- Stash.
- Create, delete or rename branches.
- Create, rename or delete worktrees.
- Force push.
- Merge or rebase, or resolve conflicts.
- GitHub pull request integration.
- Multiple windows.
- Run on Intel Macs (Apple silicon only) or on macOS before 26.

Use the command line or another client for these.

## Install

1. Download `Glance-<version>.dmg` from [GitHub Releases](../../releases).
2. Open it and drag Glance to Applications.

Glance is not notarized. On first launch macOS says "Apple could not verify “Glance” is free of malware" and offers only Done or Move to Trash: click Done, then open System Settings, Privacy & Security, scroll to the message about Glance and click "Open Anyway". Or remove the quarantine flag:

```sh
xattr -dr com.apple.quarantine /Applications/Glance.app
```

Requirements:

- Apple silicon Mac
- macOS 26 or newer
- git installed: Xcode Command Line Tools (`xcode-select --install`) or Homebrew git

Glance shows author avatars by asking `avatars.githubusercontent.com` for the commit author's email; besides that, the only network traffic is git itself: your fetch, pull and push, and a background fetch every 30 minutes while a window is open.

## Usage

Open a repository with File, Open (⌘O), or switch between known ones with ⌘T. Use File, Import from GitHub Desktop to bring in the repositories GitHub Desktop already knows.

Open a repository from the command line or another tool:

```sh
open "glance://open?path=%2FUsers%2Fme%2Fproject&tab=changes"
```

`path` is the percent-encoded path of a repository or one of its worktrees; `tab` is `changes` or `history` and is optional.

| Shortcut | Action |
|---|---|
| ⌘O | Open a repository |
| ⌘T | Switch repository |
| ⌘1 / ⌘2 | Changes / History tab |
| ⌘B | Show branches |
| ⌘P | Push |
| ⇧⌘P | Pull |
| ⇧⌘T | Fetch |
| ⌘R | Refresh |
| ⌃` | Open in Terminal |
| ⇧⌘F | Show in Finder |

Repository, Copy Path copies the repository path.

## Build from source

You need Xcode 26, a Rust toolchain from [rustup](https://rustup.rs) and xcodegen (`brew install xcodegen`).

```sh
./script/build-app.sh
```

builds the Rust core for `aarch64-apple-darwin`, generates the uniffi Swift bindings, generates the Xcode project from `app/project.yml` and builds the Release app into `.build/xcode/Build/Products/Release/Glance.app`.

```sh
./script/install.sh [--open]
```

builds and installs it into `/Applications`.

```sh
./script/make-dmg.sh [--no-build]
```

builds, ad-hoc signs and packs `dist/Glance-<version>.dmg`, then prints its path and sha256.

Core tests:

```sh
CARGO_TARGET_DIR="$PWD/.build/cargo" MACOSX_DEPLOYMENT_TARGET=26.0 \
  cargo test --manifest-path core/Cargo.toml --target aarch64-apple-darwin
```

## Performance budgets

`./script/perf.sh` (`--no-build` when the app is already built) generates large repositories (5000 commits, thousands of files, 100 branches, big commits and a 5000-line file) and checks every measurement against a budget; it exits non-zero when one is exceeded.

Core read paths (`core/tests/perf.rs`, median of 9 runs): opening a repository and HEAD 10 ms, working changes 60 ms, a modified-file diff 10 ms, a diff of a 5000-line file with highlighting 150 ms, a history page 10 ms, a commit and its diffs 10 ms, context expansion 75 ms, branches 20 ms.

App timings:

| Metric | Budget |
|---|---|
| Changes open | 300 ms |
| Startup to first Changes | 500 ms |
| Changes refresh | 200 ms |
| First commits | 700 ms |
| Commit open | 150 ms |
| Diff open | 100 ms |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT, see [LICENSE](LICENSE).
