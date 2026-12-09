# Contributing

Glance is a read-and-sync git client: it shows changes, history and diffs, switches branches and worktrees, and runs fetch, pull and push. Committing, staging, discarding, stash, branch management, merge/rebase and conflict resolution are out of scope; pull requests for them will not be merged.

## Requirements

- Apple silicon Mac, macOS 26 or newer
- Xcode 26
- Rust toolchain via [rustup](https://rustup.rs)
- xcodegen: `brew install xcodegen`
- git (Xcode Command Line Tools or Homebrew)

## Layout

- `core/` is the Rust library: gix for reads, system git for checkout, fetch, pull and push, exposed to Swift through uniffi.
- `app/` is the SwiftUI app. `app/project.yml` is the xcodegen spec; the Xcode project is generated and not committed.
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

Core tests run with the same environment `script/build-core.sh` sets up:

```sh
CARGO_TARGET_DIR="$PWD/.build/cargo" MACOSX_DEPLOYMENT_TARGET=26.0 \
  cargo test --manifest-path core/Cargo.toml --target aarch64-apple-darwin
```

## Testing the app

Run test instances with their own settings directory and a repository you can throw away:

```sh
open -g -n .build/xcode/Build/Products/Release/Glance.app --args \
  --support-dir <temp dir> --repo <path>
```

Such an instance keeps its settings and `glance.log` in the support dir. Do not test on the installed app or your own settings, and do not run checkout, fetch, pull or push in repositories you care about.

## Performance

Speed is the point of the project. Run `./script/perf.sh` (`--no-build` when the app is already built) before submitting a change and include its tables in the pull request. It times every core read path on large generated repositories (`core/tests/perf.rs`) and the app's startup, Changes open and refresh, history, commit and diff timings, each against a budget.

A budget breach is a regression to fix, not a number to raise. Raise a budget only with a reason written in the pull request. A new read path or screen gets its own measurement and budget in the same change.

## Style

Match the surrounding code. Swift uses 2-space indentation, `async/await` and no comments unless something is genuinely unclear.
