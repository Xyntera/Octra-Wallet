# Octra Rust core (vendored)

Rust core library for Octra Wallet, vendored from
Xyntera/octra-core-rust — see [VENDORED.md](VENDORED.md) for the
source commit and local divergences (notably the library name
`octra_rust_core`, to avoid colliding with the C++ PVAC
`liboctra_core.*`).

Modules: `sealed` (sealed-circle crypto), `address` (base58 codec,
circle-id derivation), `eip55`, `chunks` (hash-verified chunked
asset reassembly — security finding (c) fix), `ffi` (C ABI).

Integration status: **chunks only** is wired into the app
(`lib/native/octra_rust_core.dart` +
`lib/utils/chunk_reassembly.dart`, used by `lib/circle_server.dart`
`_reassemble`, with a hash-verifying Dart fallback when the native
library cannot load). Sealed/address/eip55 call sites still use
the Dart implementations.

## Build

```sh
cargo test --release          # host tests
./build_android.sh            # jniLibs/<abi>/liboctra_rust_core.so (3 ABIs)
./build_linux.sh              # target/linux/liboctra_rust_core.so
./build_macos.sh              # target/macos/liboctra_rust_core.dylib
./build_windows.sh            # target/windows/octra_rust_core.dll
./build_ios.sh                # target/ios/liboctra_rust_core.a (not wired)
```

Android needs `ANDROID_NDK_HOME` and the rustup targets
`aarch64-linux-android`, `armv7-linux-androideabi`,
`x86_64-linux-android`.
