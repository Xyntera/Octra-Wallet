#!/usr/bin/env bash
# macOS build of the Octra PVAC core (liboctra_core.dylib).
# No OpenSSL/TweetNaCl: stealth glue lives in the Rust core +
# Dart fallback (PVAC glue plan). The app bundles the dylib
# under Contents/Frameworks (see octra_core_bridge.dart).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WEBCLI_DIR="${WEBCLI_DIR:-$REPO_ROOT/native/vendor/webcli-legacy}"
OUT_DIR="$SCRIPT_DIR/target/macos"
# Single-arch by default (matches the build host); override with
# MACOS_ARCH=x86_64 on Intel runners.
MACOS_ARCH="${MACOS_ARCH:-$(uname -m)}"

# PVAC requires hardware AES: Apple Silicon has the arm64 crypto
# extensions by default; Intel needs AES-NI enabled explicitly.
ARCH_FLAGS=()
if [[ "$MACOS_ARCH" == "x86_64" ]]; then
  ARCH_FLAGS+=(-maes)
fi

mkdir -p "$OUT_DIR"

# Extended profile stack (symbol-renamed; see ext_defs.sh).
source "$SCRIPT_DIR/ext_defs.sh"

clang++ -std=c++17 -O2 -fPIC -arch "$MACOS_ARCH" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  -c "$SCRIPT_DIR/octra_core.cpp" \
  -I"$WEBCLI_DIR" -I"$WEBCLI_DIR/lib" -I"$WEBCLI_DIR/pvac" -I"$WEBCLI_DIR/pvac/include" \
  -o "$OUT_DIR/octra_core.o"

clang++ -std=c++17 -O2 -fPIC -arch "$MACOS_ARCH" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  -c "$WEBCLI_DIR/pvac/pvac_c_api.cpp" \
  -I"$WEBCLI_DIR" -I"$WEBCLI_DIR/lib" -I"$WEBCLI_DIR/pvac" -I"$WEBCLI_DIR/pvac/include" \
  -o "$OUT_DIR/pvac_c_api.o"

clang++ -std=c++17 -O2 -fPIC -arch "$MACOS_ARCH" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  -c "$SCRIPT_DIR/octra_core.cpp" $EXT_DEFS \
  -I"$EXT_DIR" -I"$EXT_DIR/lib" -I"$EXT_DIR/pvac" -I"$EXT_DIR/pvac/include" \
  -o "$OUT_DIR/octra_core_ext.o"

clang++ -std=c++17 -O2 -fPIC -arch "$MACOS_ARCH" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  -c "$EXT_DIR/pvac/pvac_c_api.cpp" $EXT_DEFS \
  -I"$EXT_DIR" -I"$EXT_DIR/lib" -I"$EXT_DIR/pvac" -I"$EXT_DIR/pvac/include" \
  -o "$OUT_DIR/pvac_c_api_ext.o"

clang++ -std=c++17 -O2 -fPIC -arch "$MACOS_ARCH" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} -dynamiclib \
  "$OUT_DIR/octra_core.o" \
  "$OUT_DIR/pvac_c_api.o" \
  "$OUT_DIR/octra_core_ext.o" \
  "$OUT_DIR/pvac_c_api_ext.o" \
  -I"$WEBCLI_DIR" \
  -I"$WEBCLI_DIR/lib" \
  -I"$WEBCLI_DIR/pvac" \
  -I"$WEBCLI_DIR/pvac/include" \
  -install_name @rpath/liboctra_core.dylib \
  -o "$OUT_DIR/liboctra_core.dylib"

echo "$OUT_DIR/liboctra_core.dylib"
