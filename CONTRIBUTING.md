# Contributing

Glance is a read-and-sync git client: it shows changes, history and diffs, switches branches and worktrees, and runs fetch, pull and push. It also reviews pull requests and merge requests (read, comment, send a verdict), but never creates, merges or closes them. Committing, staging, discarding, stash, branch management, merge/rebase and conflict resolution are out of scope; pull requests for them will not be merged.

## Requirements

- Apple silicon Mac, macOS 26 or newer
- Xcode 26
- Rust toolchain via [rustup](https://rustup.rs)
- xcodegen: `brew install xcodegen`
- git (Xcode Command Line Tools or Homebrew)

## Layout

- `core/` is the Rust library: gix for reads, system git for checkout, fetch, pull and push, exposed to Swift through uniffi.
- `app/` is the AppKit app. `app/project.yml` is the xcodegen spec; the Xcode project is generated and not committed.
- `script/` holds the build, install, packaging and performance scripts.

## Build and test

```sh
./script/build-app.sh
```

builds the core, generates the Xcode project and builds the Release app into `.build/xcode/Build/Products/Release/Glance.app`. The Release build must have no warnings.

```sh
./script/install.sh
```

installs it into `/Applications`.

Core tests run with the same environment as the build (`script/cargo-env.sh`):

```sh
./script/test-core.sh
```

## Testing the app

Run test instances with their own settings directory and a repository you can throw away:

```sh
open -g -n .build/xcode/Build/Products/Release/Glance.app --args \
  --support-dir <temp dir> --repo <path>
```

Such an instance keeps its settings and `glance.log` in the support dir. Do not test on the installed app or your own settings, and do not run checkout, fetch, pull or push in repositories you care about.

Edit mode on the Changes tab (Edit button, ⌘E or an Option-double-click on a diff line) opens the whole file in an editor and writes the working file on disk; it never stages the change or makes a commit. `./script/test-edit.sh` drives editing through launch steps (`--edit-line`, `--double-click-line` (an Option-double-click), `--type`, `--escape`, `--save`, …) that run in the order given. When any such step is present, `--checkout <branch>` becomes one of the steps at its place in that order; without them it checks the branch out at startup.

Text selection and the diff layout are covered by `./script/test-diff.sh`: dragging or double-clicking in the diff and copying (`--select-text <line>:<col>[-<line>:<col>]`, `--double-click-text <line>:<col>`, `--copy-selection`), resizing the window, and keeping the selected file or commit when the list refreshes. A drag across lines copies the line text without the gutter numbers and the `+`/`-` markers; a double-click selects a word and a triple-click the line. The clean file view is checked here too: `--clean-file` starts with it on, `--toggle-clean-file` switches it and `--check-view` logs the header buttons, menu items and row counts of the shown diff, and `--fail-clean-fill` makes the clean file load fail. The Review tab never shows the clean file (`script/test-review/clean.sh`). Options: `--no-build` and `--shots <dir>`.

The Open in Editor button and the Repository menu entries are covered by `./script/test-editors.sh`: it builds small projects (web, React Native, native iOS, Android, Python, Go, monorepo) and checks project detection, which editors the menu lists and in which order, what the button and the menu open (the project, plus the selected file on the Changes, History and Review tabs), worktrees, the editor remembered per repository, Other…, and how each editor is started (the executable and arguments are logged). No real editor is ever launched. Flags: `--fake-editors <ids>` lists the bundle ids that count as installed, `--fake-editors-dir <dir>` puts the fake apps in a folder, `--log-open-external` logs what would be opened instead of opening it, `--fake-running-editors <ids>` lists the bundle ids that count as running (Xcode waits only when it is not), `--editor-scan-delay-ms <n>` delays the project scan, and `--editor menu|menu-now|click|click-now|pick:<key>|other:<path>` is a launch step that reads the menu, presses the button, picks an entry or adds an app (the `-now` forms do not wait for the scan). Options of the script: `--no-build` and `--shots <dir>`.

## Review tests

```sh
./script/test-review.sh
```

runs the Review tab checks, one script per area in `script/test-review/`: accounts, agent, agentui, diff, drafts, filter, forge, persist, settings, submit, submitfixes, threads, threadsrich and panel. Options: `--no-build`, `--only <area>` and `--shots <dir>`.

The tests use fake `gh`, `glab`, `claude` and `codex` from `script/test-review/fakes`, passed with `--tools-path <dir>`. The runner adds `--tools-only` to every launch, which makes that directory the only place the app looks for tools (a test without its own fakes gets an empty directory with a link to `git`). The fakes read `GH_CONFIG_DIR`, `GLAB_CONFIG_DIR` and `GH_TOKEN` and answer per account, and a fake `ssh` answers `ssh -G` for host aliases. The tests never reach the real services or networks, and they never run a real agent.

The Review tab finds the right account per repository: it resolves SSH host aliases with `ssh -G`, collects the default gh or glab config plus every config found in the folders added under Settings, Accounts, and probes them in order with one read of the repository. Keep real folder names, logins and host aliases out of code, fixtures, docs and logs.

## Testing quick edit

`Glance --edit <file>[:N]` opens a single file in its own window, with no repository window; `app/Resources/glance` is the command-line script that starts it (`open -n -a Glance.app --args --edit <path>`). Launch it like any test instance, with `--support-dir`.

```sh
./script/test-quick-edit.sh [--no-build] [--only <area>] [--shots <dir>]
```

builds the app (unless `--no-build`) and runs the scenarios in `script/test-quick-edit/<area>.sh`. `--only` runs one area: `cli`, `git`, `lang`, `launch`, `missing`, `open`, `quit`, `refuse` or `save`. `--shots` keeps screenshots in the given folder. A new scenario goes into the file of its area; the runner picks area files up by itself.

Scenarios that need LaunchServices (the `glance` script, `open -n`) run on a copy of the app with its own bundle id, `org.golishnikov.glance.test.<hash of the checkout>`, ad-hoc signed and removed from LaunchServices on exit. Tests never reach the installed Glance, its settings or its URL handlers.

## Performance

Speed is the point of the project. Run `./script/perf.sh` (`--no-build` when the app is already built) before submitting a change and include its tables in the pull request. It times every core read path on large generated repositories (`core/tests/perf.rs`) and the app's startup, Changes open and refresh, history, commit and diff timings, and editing a 20 000-line file (`edit-start-ms`, `edit-keystroke-ms`, `edit-highlight-ms`, `edit-save-ms`) and quick edit (`quick-open-ms`, `quick-open-wall-ms`, `quick-open-repo-ms`, `quick-highlight-ms`, `quick-bars-ms`), each against a budget.

A budget breach is a regression to fix, not a number to raise. Raise a budget only with a reason written in the pull request. A new read path or screen gets its own measurement and budget in the same change.

## Style

Match the surrounding code. Swift uses 2-space indentation, `async/await` and no comments unless something is genuinely unclear.
