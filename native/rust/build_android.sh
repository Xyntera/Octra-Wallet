#!/usr/bin/env bash
# Build liboctra_rust_core.so for all three Android ABIs into
# android/app/src/main/jniLibs/<abi>/ (alongside the C++ PVAC core).
# Requires: cargo + rustup targets aarch64-linux-android,
# armv7-linux-androideabi, x86_64-linux-android, and ANDROID_NDK_HOME.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
API="${ANDROID_API:-21}"
HOST_TAG="${ANDROID_HOST_TAG:-linux-x86_64}"
if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
  echo "ANDROID_NDK_HOME is required" >&2; exit 1
fi
NDK_BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG/bin"
cd "$SCRIPT_DIR"
build_abi() {
  local abi="$1" target="$2" clang_prefix="$3" env_var="$4"
  local linker="$NDK_BIN/${clang_prefix}${API}-clang"
  if [[ ! -x "$linker" ]]; then echo "missing linker: $linker" >&2; exit 1; fi
  env "$env_var=$linker" cargo build --release --lib --target "$target"
  local out="$REPO_ROOT/android/app/src/main/jniLibs/$abi"
  mkdir -p "$out"
  cp "target/$target/release/liboctra_rust_core.so" "$out/"
  echo "built $out/liboctra_rust_core.so"
}
build_abi arm64-v8a   aarch64-linux-android   aarch64-linux-android   CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER
build_abi armeabi-v7a armv7-linux-androideabi armv7a-linux-androideabi CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER
build_abi x86_64      x86_64-linux-android    x86_64-linux-android    CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER
