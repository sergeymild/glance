#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
target="aarch64-apple-darwin"
export PATH="$HOME/.cargo/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET="26.0"
export CARGO_TARGET_DIR="$root/.build/cargo"
export CARGO_HOME="$(cd "${CARGO_HOME:-$HOME/.cargo}" && pwd -P)"

cargo build --release --manifest-path "$root/core/Cargo.toml" --target "$target"

lib="$CARGO_TARGET_DIR/$target/release/libglance_core.a"
out="$root/app/Generated"

cd "$root/core"
"$CARGO_TARGET_DIR/$target/release/uniffi-bindgen" generate \
  --library "$lib" --language swift --out-dir "$out"

mv -f "$out/glance_coreFFI.modulemap" "$out/module.modulemap"

echo "$lib"
ls "$out"
