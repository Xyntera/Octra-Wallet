#!/usr/bin/env bash
# Build octra_rust_core.dll for Windows into target/windows/
# (windows/CMakeLists.txt bundles DLLs from there). Run under
# MSYS2/Git-Bash with the x86_64-pc-windows-gnu Rust target, or
# set WINDOWS_TARGET=x86_64-pc-windows-msvc with MSVC available.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
TARGET="${WINDOWS_TARGET:-x86_64-pc-windows-gnu}"
cargo build --release --lib --target "$TARGET"
mkdir -p target/windows
cp "target/$TARGET/release/octra_rust_core.dll" target/windows/
echo "built target/windows/octra_rust_core.dll"
