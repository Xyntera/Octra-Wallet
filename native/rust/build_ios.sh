#!/usr/bin/env bash
# Build liboctra_rust_core.a for iOS (device, arm64) into
# target/ios/. Not yet wired into the Runner — iOS release is not
# shipping; kept for parity with the C++ core script.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
TARGET="${IOS_TARGET:-aarch64-apple-ios}"
cargo build --release --lib --target "$TARGET"
mkdir -p target/ios
cp "target/$TARGET/release/liboctra_rust_core.a" target/ios/
echo "built target/ios/liboctra_rust_core.a"
