#!/usr/bin/env bash
# Build liboctra_rust_core.dylib for macOS (arm64) into target/macos/
# (CI copies it into the .app Frameworks, like the C++ core).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
TARGET="${MACOS_TARGET:-aarch64-apple-darwin}"
cargo build --release --lib --target "$TARGET"
mkdir -p target/macos
cp "target/$TARGET/release/liboctra_rust_core.dylib" target/macos/
echo "built target/macos/liboctra_rust_core.dylib"
