#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/cargo-env.sh"

cargo test --release --manifest-path "$root/core/Cargo.toml" --target "$target" "$@"
