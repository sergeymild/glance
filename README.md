# Glance

A native macOS git client for looking at work: what changed in the working copy, what is in the history, what a diff looks like, and a quick fix in place. It is a fast replacement for GitHub Desktop when you review code rather than commit it. It also reviews GitHub pull requests and GitLab merge requests: it reads them and their discussions, sends comments and a verdict. It never creates, merges or closes them.

The core is written in Rust (gix for reads, the system `git` for checkout, fetch, pull and push) and the UI is AppKit.

![Changes tab, dark](docs/screenshots/changes-dark.png)

![History tab, dark](docs/screenshots/history-dark.png)

![Changes tab, light](docs/screenshots/changes-light.png)

![Edit mode, dark](docs/screenshots/edit-dark.png)

![Edit mode, light](docs/screenshots/edit-light.png)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/live-markdown-dark.gif">
  <img alt="Live Markdown in a single-file window" src="docs/screenshots/live-markdown.gif">
</picture>

## Why

- Fast. Startup, opening a repository and showing its changes are measured and held to budgets (see [Performance budgets](#performance-budgets)). Large repositories with thousands of changed files stay responsive.
- Native. AppKit controls, system appearance and themes, no web view.
- Small. The app is about 50 MB on disk, against 1.1 GB for GitHub Desktop, and it uses about a third of the memory.
- Live. The Changes tab follows the working copy through FSEvents; no manual refresh needed.

## Features

- Changes tab: working copy against HEAD, updated live.
- History tab: commit list, per-commit file list and diffs.
- Diffs with tree-sitter syntax highlighting, word-level change marks inside modified lines and context expansion. Select diff text with the mouse and copy it with ⌘C; long lines scroll sideways. Two arrows in the diff header (View, Next Change / Previous Change) jump to the next or previous change that is not on screen, with a counter like 2 / 5; the change stops a third of the way down and flashes briefly.
- Clean file view: the whole file as it is after the change, with only the added and changed lines highlighted (see [Clean file](#clean-file)).
- Open in Editor: a button in the top bar opens the worktree or repository, and the selected file, in the editor that fits the project (see [Open in Editor](#open-in-editor)).
- Status filter on every changed files list.
- Edit mode: change the whole file in place from its diff (see [Editing](#editing)).
- Themes: light and dark themes from the View menu, plus your own as JSON files (View → Open Themes Folder).
- Branches: switch and check out branches with ahead/behind counts. A branch checked out in another worktree is marked with a folder, and picking it opens that worktree.
- Worktrees: switch between linked worktrees of a repository. The list refreshes when Glance comes to the front; a worktree whose folder is gone is hidden, except a locked one (say, on an unmounted volume), which stays in the list marked Missing and cannot be opened. Worktrees nested inside the repository folder do not show up in its Changes.
- Nested repositories ("Module") shown next to the parent.
- Fetch, pull and push with GitHub Desktop-like states.
- Repository picker with import from GitHub Desktop.
- Review tab (⌘3): review a pull request or merge request, with optional AI review (see [Review](#review)).
- `glance://` links to open a repository from other tools.
- Quick edit: open a single file in its own small window, from the command line (see [Opening a single file](#opening-a-single-file)). Markdown files open as live Markdown, styled in place while you type.

## Glance vs GitHub Desktop

### Performance

Measured on an Apple M5 Max, macOS 27.2.1, Glance 0.1.0 (the 0.2.0 timings are in [Performance budgets](#performance-budgets)) against GitHub Desktop 3.7.2 (official arm64 build, fresh profile). Warm runs: timings are medians of 7 launches (14 for History), memory and CPU medians of 3. Two repositories: a generated one with 5,000 commits and 4,001 changed files, and a clone of [git/git](https://github.com/git/git) (83,252 commits) with 50 edited files. Times are counted from process start; Desktop was timed through its DevTools protocol by polling the rendered DOM, Glance from its own log. For "select a commit", Glance was launched straight onto the commit (no click), Desktop got a synthetic click in its DOM; Desktop also ran its usual background fetch and had the DevTools port open during the runs.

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
| Edit a file in the app | ✓ | — |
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
| Pull requests and merge requests | review only | ✓ |
| Intel Macs | — | ✓ |
| macOS before 26 | — | ✓ |
| Windows | — | ✓ |

## What Glance doesn't do

- Commit, stage, unstage or discard changes (it can edit a file in place, nothing more).
- Stash.
- Create, delete or rename branches.
- Create, rename or delete worktrees.
- Force push.
- Merge or rebase, or resolve conflicts.
- Create, merge or close pull requests or merge requests. The Review tab only reads them and sends comments and a verdict.
- Multiple repository windows (each file opened with `glance` gets its own window, though).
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

Glance shows author avatars by asking `avatars.githubusercontent.com` for the commit author's email. Besides that, the network traffic is git itself (your fetch, pull and push, and a background fetch every 30 minutes while a window is open), plus the `gh` and `glab` calls the Review tab makes and the `claude` or `codex` CLI when you run an AI review.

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
| ⌘1 / ⌘2 / ⌘3 | Changes / History / Review tab |
| ⌘B | Show branches |
| ⌘E | Edit the file |
| ⌥⌘L | Show the clean file instead of the diff, or back |
| ⌥⌘↓ / ⌥⌘↑ | Next / previous change in the diff (not in Edit mode) |
| ⇧⌘O | Open the file in its default app |
| ⌘P | Push |
| ⇧⌘P | Pull |
| ⇧⌘T | Fetch |
| ⌘R | Refresh |
| ⌃` | Open in Terminal |
| ⇧⌘E | Open the worktree or repository, and the selected file, in the editor |
| ⇧⌘F | Show in Finder |
| ⌘, | Settings |

Repository, Copy Path copies the repository path.

## Clean file

The button with a document icon in the diff header (before the full-file button), View, Show Clean File or ⌥⌘L shows the whole file as it is after the change: no deleted lines, one column of new line numbers and no +/- signs. Added and changed lines are highlighted green, and the changed words inside a modified line are highlighted stronger, as in the diff. The change counter and the next / previous change arrows (⌥⌘↓ / ⌥⌘↑) jump between the highlighted changes; a spot where lines were only deleted is not shown and not counted.

It works on the Changes and History tabs only; it is not available on the Review tab, where the button is hidden and the menu item is disabled and the diff always stays a diff, so review comments keep their old and new line numbers. The choice is remembered between launches. The full-file button is hidden while the clean file is on. For a file too large for the full view (over 20,000 lines) the button is disabled; for a deleted or binary file it is hidden.

## Open in Editor

The button to the right of the folder button in the top bar opens the project in an editor. It shows the icon of the editor it will use; the arrow next to it opens the menu. The same is in the Repository menu: Open in <Editor> (⇧⌘E) and the Open in… submenu.

It opens the selected worktree, or the repository when none is selected. If a file is selected on the Changes, History or Review tab and exists on disk, it is opened too; on the Review tab only when the review belongs to the opened repository.

Glance looks at the repository root and one level of subfolders (skipping `node_modules`, build folders and similar) to guess the project type:

| Project | Editors offered |
|---|---|
| Web (`package.json`) | WebStorm, VS Code, Cursor, Zed |
| React Native (`react-native` in dependencies) | WebStorm, VS Code; Xcode on `ios/*.xcworkspace`, Android Studio on `android/` |
| Xcode (`.xcworkspace`, `.xcodeproj`, `Package.swift`, XcodeGen `project.yml` with targets) | Xcode |
| Android (Gradle) | Android Studio, IntelliJ IDEA |
| Python | PyCharm, VS Code |
| Rust | RustRover, VS Code, Zed |
| Go | GoLand, VS Code |
| Anything else | VS Code, Cursor, Zed, Sublime Text |

The menu lists the matching editors that are installed first, then the other installed ones, then Other… to pick any app (it is added to the menu and opened). Supported editors: VS Code (and Insiders), Cursor, Zed, Sublime Text, WebStorm, IntelliJ IDEA, PyCharm, Android Studio, Xcode, RustRover, GoLand and Fleet. The editor you chose last is remembered for each repository and is what the button opens next time.

How each editor is started:

- JetBrains IDEs (and Android Studio): the app is started with the paths as arguments, and a running IDE takes them.
- VS Code, Cursor, Zed and Sublime Text: through the command-line tool inside the app. If it is missing or fails, the app is opened the normal way.
- Xcode: the project first, then the file, so the file lands in the project window.
- Fleet and apps chosen with Other…: opened the normal way.

## Opening a single file

`glance <file>[:line]` opens one file in its own editor window, without the repository window. The title shows the file name and its folder. Each call starts a new Glance process:

```sh
glance notes.md
glance src/main.rs:120
glance -- ./-odd-name.txt
```

The command is a script inside the app, at `Glance.app/Contents/Resources/glance`. Glance does not install it; link it into your `PATH` yourself:

```sh
ln -s /Applications/Glance.app/Contents/Resources/glance ~/.local/bin/glance
```

`:N` jumps to line N. If a file really is named `name:12`, it is opened as is. `--` ends the options. Several files open one window each. `glance` with no files brings Glance to the front. Exit codes: 0 on success, 1 when the folder of a new file does not exist, 2 for a folder, 64 for an unknown option. `glance --help` lists the environment variables.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/live-markdown-dark.gif">
  <img alt="Live Markdown in a quick edit window: markers appear on the caret line, a list continues on Enter, a checkbox is ticked, the source view toggles with Shift-Command-M" src="docs/screenshots/live-markdown.gif">
</picture>

A .md file is edited as it looks: headings, emphasis, lists, tasks, quotes, code blocks and tables are styled in the text itself, and the Markdown markers show only on the line the caret is on. Enter continues a list, Tab and Shift-Tab indent items, a click ticks a checkbox and Command-click opens a link. Shift-Command-M switches to the raw source and back. The file stays plain Markdown on disk.

The editor is the same as Edit mode (find, undo, comment toggle, byte-exact saves), plus:

- A file that does not exist opens empty and is created on the first save. Its folder must exist.
- Symlinks are written through to the target.
- Closing the window or quitting saves the edits automatically. If that save fails, a sheet asks Stay or Discard Changes.
- A file in a folder you cannot write to is written in place. If the save fails (a read-only file, for example), a sheet offers Stay or Discard Changes.
- Syntax highlighting appears right after the first frame. Toggle Comment is off for languages Glance does not know.
- Inside a git repository, the gutter shows change bars against HEAD.
- A .md or .markdown file opens as live Markdown: headings, lists, tasks, quotes, code blocks and tables are styled and the markers hide away from the caret. View, Show Markdown Source (⇧⌘M) switches to the raw text with syntax highlighting and back; the caret, selection, scroll position, unsaved edits and undo history stay. The mode belongs to the window and is not remembered.

Glance refuses folders, files that are not regular, binary files, files that are not UTF-8 (UTF-16 and UTF-32 with a BOM included), files with unusual line breaks, lines over 20,000 characters, files over 100,000 lines or 16 MB, and files it cannot read. It tells you why.

Not supported yet: Open With, opening from Finder or the Dock, sending a file to a Glance that is already running, and reloading a file that changes on disk.

## Editing

On the Changes tab you can edit the whole file the diff shows. Option-double-click a diff line, press the Edit button or ⌘E; Esc, ⌘E or the same button leaves Edit mode and saves. Editing writes the working file on disk; it never stages anything or makes a commit.

- Syntax highlighting with tree-sitter, line numbers and change bars against HEAD in the gutter. Line numbers roll to their new values as lines are inserted.
- Find (⌘F) in the file; with a one-line selection it searches for that text right away. Undo and redo.
- Comment toggle (⌘/) that knows the language, with block comments for CSS, HTML and Markdown.
- Saves are byte-exact: CRLF line endings and a BOM are kept. A dot marks unsaved changes.
- Changes are saved when you leave: another file, tab, repository, a pull, a branch switch, closing the window or quitting.
- If the file changes on disk while you edit, a sheet asks whether to keep your version or use the disk version.
- Files that cannot be edited here (deleted, binary, conflicted, symlinks, not UTF-8, empty, too large or with a very long line) say why next to the Edit button.

| Shortcut | Action |
|---|---|
| Option-double-click a diff line | Edit the file at that line |
| Drag over diff text, then ⌘C | Copy the selected text (without line numbers and +/- marks) |
| Double-click a word in the diff | Select the word (triple-click: the line) |
| Double- or triple-click and drag | Extend the selection by words or lines, in either direction |
| Shift-click | Extend the selection to the click |
| ⌘E | Enter or leave Edit mode |
| Esc | Leave Edit mode |
| ⌘S | Save |
| ⌘F | Find |
| ⌘G / ⇧⌘G | Find next / previous |
| ⌘/ | Toggle comment |
| ⇧⌘M | Show Markdown source or formatted Markdown (single-file window of a .md file) |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⇧⌘O | Open the file in its default app |

## Review

The Review tab (⌘3) reviews a pull request or merge request without leaving the app.

- Pick a branch (local or remote) and a base: the PR or MR target, or origin/HEAD when there is none.
- Files and the diff are taken against the merge-base of the two.
- Read the PR or MR and its discussions; reply to threads and resolve them.
- Draft comments on lines and ranges. Drafts are stored locally until you send them, and you can preview them first.
- Send inline comments with a verdict: Approve, Request changes or Comment on GitHub; Approve, Comment or Revoke approval on GitLab.
- Mark as reviewed sets a local mark, shown in History. It is not sent to the forge.

Glance does not create, merge or close pull requests or merge requests.

### GitHub and GitLab access

Review uses your `gh` and `glab` CLIs, so both must be installed and logged in. For Enterprise or self-hosted hosts, log in to that host with them. Glance stores no tokens.

If a remote uses an SSH host alias from your `~/.ssh/config`, Glance asks `ssh -G` for the real host name (and follows `url.<base>.insteadOf`). If different projects use different accounts, keep each project's `gh` or `glab` config in its own folder (`GH_CONFIG_DIR`, `GLAB_CONFIG_DIR`), add the parent folder in Settings, Accounts, and Glance finds configs up to two levels down. For each repository it picks the account that can open it, remembers the choice, and shows an Account popup in the Review panel when more than one account could be used. The folder list and the choices stay in Glance's own settings. For a forge behind Cloudflare Access, the Access token is passed to `gh` and `glab` as a command-line header, so other local users can see it with `ps`; it is short-lived.

### AI review

The Review tab can run an AI agent on the branch. It uses whichever `claude` or `codex` CLI you have installed, and runs in a temporary worktree.

- Claude runs restricted: no shell, project settings and MCP servers are ignored, and only read-only tools are allowed. Fix runs may only edit files.
- Codex reviews run in Codex's read-only sandbox with your own Codex configuration, and fixes in its workspace-write sandbox. Codex starts whatever MCP servers your own Codex configuration lists. Codex is less confined than Claude here, so use Claude when you review a branch you do not trust.
- A fix cannot change anything outside the working files: Glance restores `.git/config`, `.git/hooks` and `.git/info` if the agent touched them, and refuses a patch that touches any file other than the finding's own.
- Levels Low, Medium, High and Max; you choose the model.
- Findings appear at their lines with Fix, To comment or Dismiss. Apply fixes edits the working copy and does not commit.
- Comments-only mode produces comments and no fixes.
- Comments are written in the repository's language: PR comments, then commit messages, then the system language. Settings can set it instead.

Settings (⌘,) has the Review defaults: agent, model, level, comment language and "How to write review comments".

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
./script/test-core.sh
```

## Performance budgets

`./script/perf.sh` (`--no-build` when the app is already built) generates large repositories (5000 commits, thousands of files, 100 branches, big commits and a 5000-line file) and checks every measurement against a budget; it exits non-zero when one is exceeded.

Core read paths (`core/tests/perf.rs`, median of 9 runs): opening a repository and HEAD 10 ms, working changes 60 ms, a modified-file diff 10 ms, a diff of a 5000-line file with highlighting 150 ms, a history page 10 ms, a commit and its diffs 10 ms, context expansion 75 ms, branches 20 ms.

App timings, measured on an Apple M5 Max (Glance 0.2.0):

| Metric | Measured | Budget |
|---|---|---|
| Changes open | 34 ms | 300 ms |
| Startup to first Changes | 191 ms | 210 ms |
| First diff | 193 ms | 210 ms |
| Changes refresh | 41 ms | 200 ms |
| First commits | 230 ms | 700 ms |
| Commit open | 75 ms | 150 ms |
| Diff open | under 1 ms | 100 ms |
| Start editing a 20,000-line file | 24 ms | 50 ms |
| Keystroke in the editor (p95) | 4.9 ms | 8 ms |
| Syntax highlight after a keystroke (p95) | 15 ms | 30 ms |
| Save | 8 ms | 150 ms |
| Review tab open, first file diff | 88 ms | 200 ms |

Quick edit (`glance <file>`) budgets, checked by the same script, counted from process start unless noted:

| Metric | What it times | Budget |
|---|---|---|
| `quick-open-ms` | File window first frame | 170 ms |
| `quick-open-wall-ms` | Same, from the `glance` command to the first frame | 200 ms |
| `quick-open-repo-ms` | First frame for a file inside a git repository | 170 ms |
| `quick-highlight-ms` | Syntax highlight, after the first frame | 150 ms |
| `quick-bars-ms` | Change bars against HEAD, after the first frame | 200 ms |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT, see [LICENSE](LICENSE).
