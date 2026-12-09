#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/cargo-env.sh"

cargo build --release --manifest-path "$root/core/Cargo.toml" --target "$target"

lib="$CARGO_TARGET_DIR/$target/release/libglance_core.a"
out="$root/app/Generated"

cd "$root/core"
"$CARGO_TARGET_DIR/$target/release/uniffi-bindgen" generate \
  --library "$lib" --language swift --out-dir "$out"

mv -f "$out/glance_coreFFI.modulemap" "$out/module.modulemap"

echo "$lib"
ls "$out"
