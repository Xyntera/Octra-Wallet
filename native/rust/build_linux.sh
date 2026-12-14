#!/usr/bin/env bash
# Build liboctra_rust_core.so for Linux desktop into target/linux/
# (linux/CMakeLists.txt bundles it when present).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
cargo build --release --lib
mkdir -p target/linux
cp target/release/liboctra_rust_core.so target/linux/
echo "built target/linux/liboctra_rust_core.so"
