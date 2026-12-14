/// Dart FFI binding for the Rust core library (`octra-core` crate,
/// vendored in `native/rust/`; built as `liboctra_rust_core.*` so it
/// cannot collide with the C++ PVAC `liboctra_core.*`).
///
/// Only the chunks surface is wired up in this slice: hash-verified
/// reassembly of chunked circle assets (security finding (c)). The
/// sealed/address/eip55 modules are in the crate but their call
/// sites still use the Dart implementations.
///
/// Loading mirrors the PVAC bridge. `OCTRA_RUST_CORE_LIB` overrides
/// the library path (tests / local dev). A failed load is NOT fatal:
/// callers fall back to the hash-verifying Dart implementation in
/// `lib/utils/chunk_reassembly.dart`, so the security property never
/// depends on this library loading.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// A verification failure reported by the Rust core. [code] is the
/// crate's typed error code (chunks: -10..-17); [message] is the
/// precise reason (e.g. which chunk's hash mismatched).
class OctraRustCoreException implements Exception {
  OctraRustCoreException(this.code, this.message);
  final int code;
  final String message;
  @override
  String toString() => 'OctraRustCoreException($code): $message';
}

typedef _FreeStringC = Void Function(Pointer<Utf8>);
typedef _FreeBytesC = Void Function(Pointer<Uint8>, Size);
typedef _LastErrorC = Pointer<Utf8> Function();
typedef _ReassembleC = Int32 Function(Pointer<Uint8>, Size,
    Pointer<Pointer<Uint8>>, Pointer<Size>, Size, Pointer<Pointer<Uint8>>,
    Pointer<Size>);

class OctraRustCore {
  OctraRustCore._(DynamicLibrary lib)
      : _freeString =
            lib.lookupFunction<_FreeStringC, void Function(Pointer<Utf8>)>(
                'octra_core_free_string'),
        _freeBytes = lib.lookupFunction<_FreeBytesC,
            void Function(Pointer<Uint8>, int)>('octra_core_free_bytes'),
        _lastError =
            lib.lookupFunction<_LastErrorC, Pointer<Utf8> Function()>(
                'octra_core_last_error'),
        _reassemble = lib.lookupFunction<
            _ReassembleC,
            int Function(Pointer<Uint8>, int, Pointer<Pointer<Uint8>>,
                Pointer<Size>, int, Pointer<Pointer<Uint8>>, Pointer<Size>)>(
            'octra_core_chunks_reassemble');

  static OctraRustCore? _cached;
  static bool _loadAttempted = false;
  static String? _lastLoadError;

  /// The loaded library, or null if it could not be loaded (the
  /// caller must use the Dart fallback). Load is attempted once.
  static OctraRustCore? tryLoad() {
    if (_loadAttempted) return _cached;
    _loadAttempted = true;
    try {
      _cached = OctraRustCore._(_openLibrary());
      _lastLoadError = null;
    } catch (error) {
      _cached = null;
      _lastLoadError = error.toString();
    }
    return _cached;
  }

  static String? get lastLoadError => _lastLoadError;

  /// Test hook: forget the cached load attempt.
  static void resetForTest() {
    _cached = null;
    _loadAttempted = false;
    _lastLoadError = null;
  }

  static DynamicLibrary _openLibrary() {
    final override = Platform.environment['OCTRA_RUST_CORE_LIB'];
    if (override != null && override.isNotEmpty) {
      return DynamicLibrary.open(override);
    }
    if (Platform.isAndroid) {
      return DynamicLibrary.open('liboctra_rust_core.so');
    }
    if (Platform.isMacOS) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return _tryOpenFirst([
            '$exeDir/../Frameworks/liboctra_rust_core.dylib',
            '$exeDir/liboctra_rust_core.dylib',
            'liboctra_rust_core.dylib',
          ]) ??
          (throw StateError('liboctra_rust_core.dylib not found'));
    }
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return _tryOpenFirst([
            '$exeDir/lib/liboctra_rust_core.so',
            '$exeDir/liboctra_rust_core.so',
          ]) ??
          DynamicLibrary.open('liboctra_rust_core.so');
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return _tryOpenFirst(['$exeDir\\octra_rust_core.dll']) ??
          DynamicLibrary.open('octra_rust_core.dll');
    }
    throw UnsupportedError('Unsupported platform for Octra Rust core');
  }

  static DynamicLibrary? _tryOpenFirst(List<String> candidates) {
    for (final path in candidates) {
      try {
        return DynamicLibrary.open(path);
      } catch (_) {
        // Fall through to the next candidate.
      }
    }
    return null;
  }

  final void Function(Pointer<Utf8>) _freeString;
  final void Function(Pointer<Uint8>, int) _freeBytes;
  final Pointer<Utf8> Function() _lastError;
  final int Function(Pointer<Uint8>, int, Pointer<Pointer<Uint8>>,
      Pointer<Size>, int, Pointer<Pointer<Uint8>>, Pointer<Size>) _reassemble;

  Never _throw(int code) {
    final ptr = _lastError();
    final message = ptr == nullptr ? 'unknown error' : ptr.toDartString();
    if (ptr != nullptr) _freeString(ptr);
    throw OctraRustCoreException(code, message);
  }

  Pointer<Uint8> _copyBytes(Uint8List bytes, Allocator alloc) {
    final ptr = alloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    ptr.asTypedList(bytes.length).setAll(0, bytes);
    return ptr;
  }

  /// Hash-verified reassembly: returns the exact asset bytes, or
  /// throws [OctraRustCoreException] with a precise code on any
  /// mismatch — corrupted chunks are rejected, never returned.
  Uint8List reassembleChunks(Uint8List manifestJson, List<Uint8List> chunks) =>
      using((alloc) {
        final ptrs = alloc<Pointer<Uint8>>(chunks.isEmpty ? 1 : chunks.length);
        final lens = alloc<Size>(chunks.isEmpty ? 1 : chunks.length);
        for (var i = 0; i < chunks.length; i++) {
          ptrs[i] = _copyBytes(chunks[i], alloc);
          lens[i] = chunks[i].length;
        }
        final out = alloc<Pointer<Uint8>>();
        final outLen = alloc<Size>();
        final code = _reassemble(
          _copyBytes(manifestJson, alloc),
          manifestJson.length,
          ptrs,
          lens,
          chunks.length,
          out,
          outLen,
        );
        if (code != 0) _throw(code);
        final result = Uint8List.fromList(out.value.asTypedList(outLen.value));
        _freeBytes(out.value, outLen.value);
        return result;
      });
}
