/// Dart FFI binding for the Rust core library (`octra-core` crate,
/// vendored in `native/rust/`; built as `liboctra_rust_core.*` so it
/// cannot collide with the C++ PVAC `liboctra_core.*`).
///
/// Wired surfaces: hash-verified chunk reassembly (slice 1,
/// security finding (c)), EIP-55 recipient checks and the address
/// codec (slice 2), sealed-circle crypto (slice 3), vault crypto
/// (slice 4), tx-building helpers (slice 5), HD
/// derivation (slice 6), Ed25519 (slice 7), stealth glue and
/// the pvac_ser parser/validator (PVAC glue plan).
///
/// Loading mirrors the PVAC bridge. `OCTRA_RUST_CORE_LIB` overrides
/// the library path (tests / local dev). A failed load is NOT fatal:
/// every caller falls back to a Dart implementation with identical
/// semantics, so no security property depends on this library
/// loading.
library;

import 'dart:developer' as developer;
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

/// Whether [s] can cross the C ABI without semantic drift: every
/// character is printable ASCII (0x21..0x7E), so there is no NUL to
/// truncate the C string, no whitespace whose trimming could differ
/// between Dart and Rust, and byte length == Dart string length.
/// Callers route anything else to the Dart implementation, keeping
/// classification semantics identical for exotic inputs. Every
/// input that can possibly be a valid address/id satisfies this.
bool isRustCoreSafeString(String s) =>
    s.codeUnits.every((c) => c >= 0x21 && c <= 0x7e);

final _fallbackLogged = <String>{};

/// Logs (once per [what] per process) that the Rust core could not
/// load and the Dart fallback is in use. Pure-function call sites
/// use this instead of logging per call.
void logRustCoreFallbackOnce(String what) {
  if (_fallbackLogged.add(what)) {
    developer.log(
      'Octra Rust core unavailable (${OctraRustCore.lastLoadError}); '
      'using Dart fallback for $what',
      name: 'octra.rust_core',
      level: 900, // WARNING
    );
  }
}

typedef _FreeStringC = Void Function(Pointer<Utf8>);
typedef _FreeBytesC = Void Function(Pointer<Uint8>, Size);
typedef _LastErrorC = Pointer<Utf8> Function();
typedef _ReassembleC = Int32 Function(Pointer<Uint8>, Size,
    Pointer<Pointer<Uint8>>, Pointer<Size>, Size, Pointer<Pointer<Uint8>>,
    Pointer<Size>);
typedef _CheckEthRecipientC = Int32 Function(Pointer<Utf8>);
typedef _StringToStringC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _BytesToStringC = Pointer<Utf8> Function(Pointer<Uint8>, Size);
typedef _Base58DecodeC = Int32 Function(
    Pointer<Utf8>, Pointer<Pointer<Uint8>>, Pointer<Size>);
typedef _StringToBoolC = Int32 Function(Pointer<Utf8>);
typedef _DeriveCircleIdC = Pointer<Utf8> Function(
    Pointer<Utf8>, Uint64, Pointer<Utf8>);
typedef _SealedResourceKeyC = Pointer<Utf8> Function(
    Pointer<Utf8>, Pointer<Utf8>);
typedef _SealedSealC = Int32 Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Uint8>,
    Size,
    Pointer<Utf8>,
    Pointer<Pointer<Utf8>>,
    Pointer<Pointer<Utf8>>);
typedef _SealedSealFixedC = Int32 Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Pointer<Utf8>>,
    Pointer<Pointer<Utf8>>);
typedef _SealedUnsealC = Int32 Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Pointer<Uint8>>,
    Pointer<Size>);
typedef _VaultDeriveKeyC = Int32 Function(
    Pointer<Utf8>, Pointer<Uint8>, Size, Pointer<Uint8>);
typedef _VaultEncryptC = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>,
    Size, Pointer<Uint8>, Pointer<Pointer<Uint8>>, Pointer<Size>);
typedef _VaultDecryptC = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>,
    Size, Pointer<Pointer<Uint8>>, Pointer<Size>);
typedef _ParseUnitsC = Pointer<Utf8> Function(Pointer<Utf8>, Uint32);
typedef _FeeOuC = Int64 Function(Int64);
typedef _DeployBodyC = Pointer<Utf8> Function(Int32);
typedef _DeriveMasterC = Int32 Function(
    Pointer<Uint8>, Size, Pointer<Uint8>, Pointer<Uint8>);
typedef _DeriveChildC = Int32 Function(
    Pointer<Uint8>, Pointer<Uint8>, Uint32, Pointer<Uint8>, Pointer<Uint8>);
typedef _DerivePathC = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint32>,
    Size, Pointer<Uint8>, Pointer<Uint8>);
typedef _Ed25519PubkeyC = Int32 Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _PvacValidateCipherC = Int32 Function(
    Pointer<Uint8>, Size, Int32, Pointer<Uint8>);
typedef _PvacValidatePubkeyC = Int32 Function(
    Pointer<Uint8>, Size, Pointer<Uint8>, Pointer<Uint8>);
typedef _StealthViewKeypairC = Int32 Function(
    Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>);
typedef _StealthSendFieldsC = Int32 Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Utf8>,
    Uint64,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>);
typedef _StealthScanOneC = Int32 Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint64>,
    Pointer<Uint8>,
    Pointer<Uint8>);
typedef _Ed25519SignC = Int32 Function(
    Pointer<Uint8>, Pointer<Uint8>, Size, Pointer<Uint8>);
typedef _DeriveForNetworkC = Int32 Function(
    Pointer<Uint8>,
    Size,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Pointer<Uint8>);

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
            'octra_core_chunks_reassemble'),
        _checkEthRecipient = lib.lookupFunction<_CheckEthRecipientC,
            int Function(Pointer<Utf8>)>('octra_core_check_eth_recipient'),
        _toChecksumAddress = lib.lookupFunction<_StringToStringC,
            Pointer<Utf8> Function(Pointer<Utf8>)>(
            'octra_core_to_checksum_address'),
        _base58Encode = lib.lookupFunction<_BytesToStringC,
            Pointer<Utf8> Function(Pointer<Uint8>, int)>(
            'octra_core_base58_encode'),
        _base58Decode = lib.lookupFunction<
            _Base58DecodeC,
            int Function(Pointer<Utf8>, Pointer<Pointer<Uint8>>,
                Pointer<Size>)>('octra_core_base58_decode'),
        _addressFromPubkey = lib.lookupFunction<_BytesToStringC,
            Pointer<Utf8> Function(Pointer<Uint8>, int)>(
            'octra_core_address_from_pubkey'),
        _isValidCircleId = lib.lookupFunction<_StringToBoolC,
            int Function(Pointer<Utf8>)>('octra_core_is_valid_circle_id'),
        _isPlausibleAddress = lib.lookupFunction<_StringToBoolC,
            int Function(Pointer<Utf8>)>('octra_core_is_plausible_address'),
        _deriveCircleId = lib.lookupFunction<_DeriveCircleIdC,
            Pointer<Utf8> Function(Pointer<Utf8>, int, Pointer<Utf8>)>(
            'octra_core_derive_circle_id'),
        _sealedResourceKey = lib.lookupFunction<_SealedResourceKeyC,
            Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)>(
            'octra_core_sealed_resource_key'),
        _sealedSeal = lib.lookupFunction<
            _SealedSealC,
            int Function(
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Uint8>,
                int,
                Pointer<Utf8>,
                Pointer<Pointer<Utf8>>,
                Pointer<Pointer<Utf8>>)>('octra_core_sealed_seal'),
        _sealedSealFixed = lib.lookupFunction<
            _SealedSealFixedC,
            int Function(
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Uint8>,
                int,
                Pointer<Uint8>,
                Pointer<Uint8>,
                int,
                Pointer<Pointer<Utf8>>,
                Pointer<Pointer<Utf8>>)>(
            'octra_core_sealed_seal_with_nonce_and_padding'),
        _sealedUnseal = lib.lookupFunction<
            _SealedUnsealC,
            int Function(
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Utf8>,
                Pointer<Pointer<Uint8>>,
                Pointer<Size>)>('octra_core_sealed_unseal'),
        _vaultDeriveKey = lib.lookupFunction<
            _VaultDeriveKeyC,
            int Function(Pointer<Utf8>, Pointer<Uint8>, int,
                Pointer<Uint8>)>('octra_core_vault_derive_key'),
        _vaultEncrypt = lib.lookupFunction<
            _VaultEncryptC,
            int Function(Pointer<Uint8>, int, Pointer<Uint8>, int,
                Pointer<Uint8>, Pointer<Pointer<Uint8>>, Pointer<Size>)>(
            'octra_core_vault_encrypt'),
        _vaultDecrypt = lib.lookupFunction<
            _VaultDecryptC,
            int Function(Pointer<Uint8>, int, Pointer<Uint8>, int,
                Pointer<Pointer<Uint8>>, Pointer<Size>)>(
            'octra_core_vault_decrypt'),
        _parseUnits = lib.lookupFunction<_ParseUnitsC,
            Pointer<Utf8> Function(Pointer<Utf8>, int)>(
            'octra_core_parse_units'),
        _bridgeApproveCalldata = lib.lookupFunction<_StringToStringC,
            Pointer<Utf8> Function(Pointer<Utf8>)>(
            'octra_core_bridge_back_approve_calldata'),
        _bridgeBurnCalldata = lib.lookupFunction<_SealedResourceKeyC,
            Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)>(
            'octra_core_bridge_back_burn_calldata'),
        _circleAssetFeeOu = lib.lookupFunction<_FeeOuC, int Function(int)>(
            'octra_core_circle_asset_fee_ou'),
        _programDeployBaseOu =
            lib.lookupFunction<_FeeOuC, int Function(int)>(
                'octra_core_program_deploy_base_ou'),
        _circleDeployBody = lib.lookupFunction<_DeployBodyC,
            Pointer<Utf8> Function(int)>('octra_core_circle_deploy_body'),
        _deriveMasterKey = lib.lookupFunction<_DeriveMasterC,
            int Function(Pointer<Uint8>, int, Pointer<Uint8>,
                Pointer<Uint8>)>('octra_core_derive_master_key'),
        _deriveChildKey = lib.lookupFunction<_DeriveChildC,
            int Function(Pointer<Uint8>, Pointer<Uint8>, int,
                Pointer<Uint8>, Pointer<Uint8>)>(
            'octra_core_derive_child_key'),
        _derivePath = lib.lookupFunction<_DerivePathC,
            int Function(Pointer<Uint8>, int, Pointer<Uint32>, int,
                Pointer<Uint8>, Pointer<Uint8>)>(
            'octra_core_derive_path'),
        _deriveForNetwork = lib.lookupFunction<_DeriveForNetworkC,
            int Function(Pointer<Uint8>, int, int, int, int, int, int,
                int, int, Pointer<Uint8>)>(
            'octra_core_derive_for_network'),
        _ed25519PublicKey = lib.lookupFunction<_Ed25519PubkeyC,
            int Function(Pointer<Uint8>, Pointer<Uint8>)>(
            'octra_core_ed25519_public_key'),
        _pvacValidateCipher = lib.lookupFunction<_PvacValidateCipherC,
            int Function(Pointer<Uint8>, int, int, Pointer<Uint8>)>(
            'octra_core_pvac_validate_cipher'),
        _pvacValidatePubkey = lib.lookupFunction<_PvacValidatePubkeyC,
            int Function(
                Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)>(
            'octra_core_pvac_validate_pubkey'),
        _stealthViewKeypair = lib.lookupFunction<_StealthViewKeypairC,
            int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>(
            'octra_core_stealth_view_keypair'),
        _stealthSendFields = lib.lookupFunction<_StealthSendFieldsC,
            int Function(
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Utf8>,
                int,
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>)>('octra_core_stealth_send_fields'),
        _stealthScanOne = lib.lookupFunction<_StealthScanOneC,
            int Function(
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>,
                Pointer<Uint8>,
                int,
                Pointer<Uint64>,
                Pointer<Uint8>,
                Pointer<Uint8>)>('octra_core_stealth_scan_one'),
        _ed25519Sign = lib.lookupFunction<_Ed25519SignC,
            int Function(Pointer<Uint8>, Pointer<Uint8>, int,
                Pointer<Uint8>)>('octra_core_ed25519_sign');

  static OctraRustCore? _cached;
  static bool _loadAttempted = false;
  static String? _lastLoadError;

  /// The loaded library, or null if it could not be loaded (the
  /// caller must use the Dart fallback). Load is attempted once.
  /// A library missing any expected symbol fails the whole load,
  /// so a stale .so can never half-wire a surface.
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
  final int Function(Pointer<Utf8>) _checkEthRecipient;
  final Pointer<Utf8> Function(Pointer<Utf8>) _toChecksumAddress;
  final Pointer<Utf8> Function(Pointer<Uint8>, int) _base58Encode;
  final int Function(Pointer<Utf8>, Pointer<Pointer<Uint8>>, Pointer<Size>)
      _base58Decode;
  final Pointer<Utf8> Function(Pointer<Uint8>, int) _addressFromPubkey;
  final int Function(Pointer<Utf8>) _isValidCircleId;
  final int Function(Pointer<Utf8>) _isPlausibleAddress;
  final Pointer<Utf8> Function(Pointer<Utf8>, int, Pointer<Utf8>)
      _deriveCircleId;
  final Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)
      _sealedResourceKey;
  final int Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Uint8>,
      int,
      Pointer<Utf8>,
      Pointer<Pointer<Utf8>>,
      Pointer<Pointer<Utf8>>) _sealedSeal;
  final int Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      Pointer<Uint8>,
      int,
      Pointer<Pointer<Utf8>>,
      Pointer<Pointer<Utf8>>) _sealedSealFixed;
  final int Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Pointer<Uint8>>,
      Pointer<Size>) _sealedUnseal;
  final int Function(Pointer<Utf8>, Pointer<Uint8>, int, Pointer<Uint8>)
      _vaultDeriveKey;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>,
      Pointer<Pointer<Uint8>>, Pointer<Size>) _vaultEncrypt;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int,
      Pointer<Pointer<Uint8>>, Pointer<Size>) _vaultDecrypt;
  final Pointer<Utf8> Function(Pointer<Utf8>, int) _parseUnits;
  final Pointer<Utf8> Function(Pointer<Utf8>) _bridgeApproveCalldata;
  final Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)
      _bridgeBurnCalldata;
  final int Function(int) _circleAssetFeeOu;
  final int Function(int) _programDeployBaseOu;
  final Pointer<Utf8> Function(int) _circleDeployBody;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)
      _deriveMasterKey;
  final int Function(
      Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)
      _deriveChildKey;
  final int Function(Pointer<Uint8>, int, Pointer<Uint32>, int,
      Pointer<Uint8>, Pointer<Uint8>) _derivePath;
  final int Function(Pointer<Uint8>, int, int, int, int, int, int, int,
      int, Pointer<Uint8>) _deriveForNetwork;
  final int Function(Pointer<Uint8>, Pointer<Uint8>) _ed25519PublicKey;
  final int Function(Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>)
      _ed25519Sign;
  final int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)
      _stealthViewKeypair;
  final int Function(Pointer<Uint8>, int, int, Pointer<Uint8>)
      _pvacValidateCipher;
  final int Function(Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)
      _pvacValidatePubkey;
  final int Function(
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Utf8>,
      int,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>) _stealthSendFields;
  final int Function(
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Pointer<Uint8>,
      int,
      Pointer<Uint64>,
      Pointer<Uint8>,
      Pointer<Uint8>) _stealthScanOne;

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

  /// Takes ownership of a Rust-allocated string: copies it to Dart
  /// and frees the original exactly once. Null stays null.
  String? _takeString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return null;
    final value = ptr.toDartString();
    _freeString(ptr);
    return value;
  }

  String? _stringArg(String arg, Pointer<Utf8> Function(Pointer<Utf8>) fn) =>
      using((alloc) => _takeString(fn(arg.toNativeUtf8(allocator: alloc))));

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

  /// EIP-55 recipient classification code: 0 valid, 1 invalid
  /// format, 2 invalid checksum, 3 unchecksummed — matching
  /// `EthRecipientCheck` declaration order in eth_address.dart.
  int checkEthRecipientCode(String address) => using(
      (alloc) => _checkEthRecipient(address.toNativeUtf8(allocator: alloc)));

  /// EIP-55 checksummed spelling, or null if [address] is not
  /// `0x` + 40 hex.
  String? toChecksumAddress(String address) =>
      _stringArg(address, _toChecksumAddress);

  /// Dart-exact base58 encoding (no leading-'1' padding; all-zero
  /// input encodes to ''). Null only on empty input.
  String? base58Encode(Uint8List bytes) => using((alloc) =>
      _takeString(_base58Encode(_copyBytes(bytes, alloc), bytes.length)));

  /// Strict base58 decoding, or null on an invalid character.
  /// (The wallet has no Dart decoder; exposed for tests/future use.)
  Uint8List? base58Decode(String s) => using((alloc) {
        final out = alloc<Pointer<Uint8>>();
        final outLen = alloc<Size>();
        final code = _base58Decode(s.toNativeUtf8(allocator: alloc), out,
            outLen);
        if (code != 0) return null;
        final result = Uint8List.fromList(out.value.asTypedList(outLen.value));
        _freeBytes(out.value, outLen.value);
        return result;
      });

  /// `"oct" + base58(SHA-256(pubkey))`.
  String addressFromPubkey(Uint8List pubkey) => using((alloc) {
        final result = _takeString(
            _addressFromPubkey(_copyBytes(pubkey, alloc), pubkey.length));
        // The crate always returns a string here (a 32-byte hash is
        // never empty input); null would mean a broken library.
        if (result == null) {
          throw OctraRustCoreException(-100, 'address_from_pubkey failed');
        }
        return result;
      });

  /// Strict circle-id shape: `oct` + 44 base58 chars.
  bool isValidCircleId(String id) =>
      using((alloc) => _isValidCircleId(id.toNativeUtf8(allocator: alloc))) !=
      0;

  /// The wallet's loose recipient sanity check (trimmed, `oct`
  /// prefix, 40..64 chars, charset deliberately not verified).
  bool isPlausibleAddress(String address) => using((alloc) =>
          _isPlausibleAddress(address.toNativeUtf8(allocator: alloc))) !=
      0;

  /// Circle deploy-id derivation (framed hashes + base58 prefix).
  /// Null only if an argument cannot cross the ABI.
  String? deriveCircleId(String ownerAddress, int deployNonce,
          String deployBody) =>
      using((alloc) => _takeString(_deriveCircleId(
            ownerAddress.toNativeUtf8(allocator: alloc),
            deployNonce,
            deployBody.toNativeUtf8(allocator: alloc),
          )));

  /// Node-side lookup key for a sealed resource path (hex SHA-256
  /// of the framed tag/circle/path). Null only if an argument
  /// cannot cross the ABI.
  String? sealedResourceKey(String circleId, String path) => using((alloc) =>
      _takeString(_sealedResourceKey(circleId.toNativeUtf8(allocator: alloc),
          path.toNativeUtf8(allocator: alloc))));

  ({String ciphertextB64, String plaintextHash}) _takeSealOutputs(
      Pointer<Pointer<Utf8>> outB64, Pointer<Pointer<Utf8>> outHash) {
    final b64 = _takeString(outB64.value);
    final hash = _takeString(outHash.value);
    if (b64 == null || hash == null) {
      throw OctraRustCoreException(-100, 'sealed seal returned no output');
    }
    return (ciphertextB64: b64, plaintextHash: hash);
  }

  /// Encrypts one sealed asset (random nonce + padding to the
  /// [paddingClass] boundary). Returns the base64 OCRS1 envelope
  /// and the keyed plaintext digest.
  ({String ciphertextB64, String plaintextHash}) sealedSeal({
    required String circleId,
    required String keyId,
    required String passphrase,
    required Uint8List plaintext,
    required String paddingClass,
  }) =>
      using((alloc) {
        final outB64 = alloc<Pointer<Utf8>>();
        final outHash = alloc<Pointer<Utf8>>();
        final code = _sealedSeal(
          circleId.toNativeUtf8(allocator: alloc),
          keyId.toNativeUtf8(allocator: alloc),
          passphrase.toNativeUtf8(allocator: alloc),
          _copyBytes(plaintext, alloc),
          plaintext.length,
          paddingClass.toNativeUtf8(allocator: alloc),
          outB64,
          outHash,
        );
        if (code != 0) _throw(code);
        return _takeSealOutputs(outB64, outHash);
      });

  /// Deterministic seal for byte-compatibility tests ONLY.
  /// Production code must use [sealedSeal] (random nonce): reusing
  /// a nonce under the same read key breaks AES-GCM.
  ({String ciphertextB64, String plaintextHash})
      sealedSealWithNonceAndPaddingForTest({
    required String circleId,
    required String keyId,
    required String passphrase,
    required Uint8List plaintext,
    required Uint8List nonce,
    required Uint8List padding,
  }) =>
      using((alloc) {
        final outB64 = alloc<Pointer<Utf8>>();
        final outHash = alloc<Pointer<Utf8>>();
        final code = _sealedSealFixed(
          circleId.toNativeUtf8(allocator: alloc),
          keyId.toNativeUtf8(allocator: alloc),
          passphrase.toNativeUtf8(allocator: alloc),
          _copyBytes(plaintext, alloc),
          plaintext.length,
          _copyBytes(nonce, alloc),
          _copyBytes(padding, alloc),
          padding.length,
          outB64,
          outHash,
        );
        if (code != 0) _throw(code);
        return _takeSealOutputs(outB64, outHash);
      });

  /// Decrypts one sealed asset. Throws [OctraRustCoreException]
  /// with the same plain-language messages as the Dart
  /// implementation (codes -1..-5) on any failure.
  Uint8List sealedUnseal({
    required String circleId,
    required String keyId,
    required String passphrase,
    required String ciphertextB64,
    required String expectedHash,
  }) =>
      using((alloc) {
        final out = alloc<Pointer<Uint8>>();
        final outLen = alloc<Size>();
        final code = _sealedUnseal(
          circleId.toNativeUtf8(allocator: alloc),
          keyId.toNativeUtf8(allocator: alloc),
          passphrase.toNativeUtf8(allocator: alloc),
          ciphertextB64.toNativeUtf8(allocator: alloc),
          expectedHash.toNativeUtf8(allocator: alloc),
          out,
          outLen,
        );
        if (code != 0) _throw(code);
        final result = Uint8List.fromList(out.value.asTypedList(outLen.value));
        _freeBytes(out.value, outLen.value);
        return result;
      });

  /// PBKDF2-HMAC-SHA256(pin, salt, 150k) -> 32-byte vault key.
  /// Byte-identical to Dart's deriveVaultKeyFromPin (fixture-
  /// proven in the crate's vault_vectors tests).
  Uint8List vaultDeriveKey(String pin, Uint8List salt) => using((alloc) {
        final out = alloc<Uint8>(32);
        final code = _vaultDeriveKey(pin.toNativeUtf8(allocator: alloc),
            _copyBytes(salt, alloc), salt.length, out);
        if (code != 0) _throw(code);
        return Uint8List.fromList(out.asTypedList(32));
      });

  /// Encrypts [plaintext] under a 32-byte [key]; returns the
  /// packed blob (nonce || ciphertext || tag). Random nonce
  /// unless [nonce] (12 bytes) is supplied.
  Uint8List vaultEncrypt(Uint8List key, Uint8List plaintext,
          {Uint8List? nonce}) =>
      using((alloc) {
        final out = alloc<Pointer<Uint8>>();
        final outLen = alloc<Size>();
        final code = _vaultEncrypt(
          _copyBytes(key, alloc),
          key.length,
          _copyBytes(plaintext, alloc),
          plaintext.length,
          nonce == null ? nullptr : _copyBytes(nonce, alloc),
          out,
          outLen,
        );
        if (code != 0) _throw(code);
        final result = Uint8List.fromList(out.value.asTypedList(outLen.value));
        _freeBytes(out.value, outLen.value);
        return result;
      });

  /// Decrypts a packed vault [blob] under a 32-byte [key].
  /// Throws [OctraRustCoreException] (-30 decrypt failed,
  /// -31 invalid payload) on any failure.
  Uint8List vaultDecrypt(Uint8List key, Uint8List blob) => using((alloc) {
        final out = alloc<Pointer<Uint8>>();
        final outLen = alloc<Size>();
        final code = _vaultDecrypt(
          _copyBytes(key, alloc),
          key.length,
          _copyBytes(blob, alloc),
          blob.length,
          out,
          outLen,
        );
        if (code != 0) _throw(code);
        final result = Uint8List.fromList(out.value.asTypedList(outLen.value));
        _freeBytes(out.value, outLen.value);
        return result;
      });

  /// Human decimal amount -> raw integer units string, Dart
  /// `_parseUnits` semantics exactly (non-digits stripped,
  /// fraction truncated). Null on bad input.
  String? parseUnits(String humanAmount, int decimals) => using((alloc) =>
      _takeString(
          _parseUnits(humanAmount.toNativeUtf8(allocator: alloc), decimals)));

  /// ERC-20 approve calldata for the bridge burn ('' on bad
  /// amount, null only if the argument cannot cross the ABI).
  String? bridgeBackApproveCalldata(String humanAmount) =>
      _stringArg(humanAmount, _bridgeApproveCalldata);

  /// Bridge burn calldata, ABI (string, uint) ('' on bad input,
  /// null only if an argument cannot cross the ABI). Recipient
  /// must be ASCII for Dart parity (see crate docs).
  String? bridgeBackBurnCalldata(String octraRecipient, String humanAmount) =>
      using((alloc) => _takeString(_bridgeBurnCalldata(
            octraRecipient.toNativeUtf8(allocator: alloc),
            humanAmount.toNativeUtf8(allocator: alloc),
          )));

  /// Circle asset put fee in ou for a raw size (wave-6 table).
  int circleAssetFeeOu(int rawBytes) => _circleAssetFeeOu(rawBytes);

  /// Program deploy base fee in ou for a payload size.
  int programDeployBaseOu(int payloadSize) =>
      _programDeployBaseOu(payloadSize);

  /// Circle deploy descriptor JSON (hashed into the circle id).
  String? circleDeployBody(bool sealed) =>
      _takeString(_circleDeployBody(sealed ? 1 : 0));

  // ── HD derivation (slice 6) ───────────────────────────────────
  // Byte-identical to lib/utils/derivation.dart (fixture-pinned
  // in the crate). Null on any native failure; callers fall back
  // to Dart, which must produce the same key.

  /// (privateKey, chainCode) or null.
  (Uint8List, Uint8List)? deriveMasterKey(Uint8List seed) => using((alloc) {
        final seedPtr = _copyBytes(seed, alloc);
        final priv = alloc<Uint8>(32);
        final chain = alloc<Uint8>(32);
        final status = _deriveMasterKey(seedPtr, seed.length, priv, chain);
        if (status != 0) return null;
        return (
          Uint8List.fromList(priv.asTypedList(32)),
          Uint8List.fromList(chain.asTypedList(32))
        );
      });

  /// (privateKey, chainCode) or null. Keys must be 32 bytes;
  /// index must fit u32.
  (Uint8List, Uint8List)? deriveChildKey(
          Uint8List parentPrivateKey, Uint8List parentChainCode, int index) =>
      using((alloc) {
        if (parentPrivateKey.length != 32 ||
            parentChainCode.length != 32 ||
            index < 0 ||
            index > 0xffffffff) {
          return null;
        }
        final priv = alloc<Uint8>(32);
        final chain = alloc<Uint8>(32);
        final status = _deriveChildKey(_copyBytes(parentPrivateKey, alloc),
            _copyBytes(parentChainCode, alloc), index, priv, chain);
        if (status != 0) return null;
        return (
          Uint8List.fromList(priv.asTypedList(32)),
          Uint8List.fromList(chain.asTypedList(32))
        );
      });

  /// (privateKey, chainCode) or null. Path indices must fit u32.
  (Uint8List, Uint8List)? derivePath(Uint8List seed, List<int> path) =>
      using((alloc) {
        if (path.any((i) => i < 0 || i > 0xffffffff)) return null;
        final pathPtr = alloc<Uint32>(path.isEmpty ? 1 : path.length);
        for (var i = 0; i < path.length; i++) {
          pathPtr[i] = path[i];
        }
        final priv = alloc<Uint8>(32);
        final chain = alloc<Uint8>(32);
        final status = _derivePath(_copyBytes(seed, alloc), seed.length,
            pathPtr, path.length, priv, chain);
        if (status != 0) return null;
        return (
          Uint8List.fromList(priv.asTypedList(32)),
          Uint8List.fromList(chain.asTypedList(32))
        );
      });

  /// 32-byte private key or null. Parameters must be in
  /// 0..2^31-1 (index 0..2^32-1) for Dart parity.
  Uint8List? deriveForNetwork(
    Uint8List seed, {
    required int networkType,
    required int network,
    required int contract,
    required int account,
    required int index,
    required int token,
    required int subnet,
  }) =>
      using((alloc) {
        final params = [networkType, network, contract, account, token, subnet];
        if (params.any((v) => v < 0 || v > 0x7fffffff) ||
            index < 0 ||
            index > 0xffffffff) {
          return null;
        }
        final out = alloc<Uint8>(32);
        final status = _deriveForNetwork(
            _copyBytes(seed, alloc),
            seed.length,
            networkType,
            network,
            contract,
            account,
            index,
            token,
            subnet,
            out);
        if (status != 0) return null;
        return Uint8List.fromList(out.asTypedList(32));
      });

  // ── Ed25519 (slice 7) ─────────────────────────────────────────
  // Byte-identical to the Dart cryptography package (RFC 8032
  // deterministic signatures). Null on native failure or a
  // non-32-byte seed; callers fall back to Dart.

  /// 32-byte public key for a 32-byte seed, or null.
  Uint8List? ed25519PublicKey(Uint8List seed) => using((alloc) {
        if (seed.length != 32) return null;
        final out = alloc<Uint8>(32);
        final status = _ed25519PublicKey(_copyBytes(seed, alloc), out);
        if (status != 0) return null;
        return Uint8List.fromList(out.asTypedList(32));
      });

  /// 64-byte signature over [message] for a 32-byte seed, or null.
  Uint8List? ed25519Sign(Uint8List seed, Uint8List message) =>
      using((alloc) {
        if (seed.length != 32) return null;
        final out = alloc<Uint8>(64);
        final status = _ed25519Sign(_copyBytes(seed, alloc),
            _copyBytes(message, alloc), message.length, out);
        if (status != 0) return null;
        return Uint8List.fromList(out.asTypedList(64));
      });

  // ── Stealth glue (PVAC glue plan item 2) ──────────────────────
  // Byte-identical to the vendored C++ stealth.hpp stack it
  // replaces (C++-generated fixtures in the crate tests). Typed
  // failures throw OctraRustCoreException (-110 low-order peer
  // key, -111 invalid recipient Ed25519 public key) so callers
  // never silently fall back on a security-relevant rejection;
  // a missing library still falls back to Dart at the helper
  // layer (lib/utils/stealth.dart).

  /// (viewSk, viewPk) for a 32-byte Ed25519 seed.
  (Uint8List, Uint8List) stealthViewKeypair(Uint8List edSeed) =>
      using((alloc) {
        final sk = alloc<Uint8>(32);
        final pk = alloc<Uint8>(32);
        final status =
            _stealthViewKeypair(_copyBytes(edSeed, alloc), sk, pk);
        if (status != 0) _throw(status);
        return (
          Uint8List.fromList(sk.asTypedList(32)),
          Uint8List.fromList(pk.asTypedList(32))
        );
      });

  /// Sender-side stealth fields: (ephPub, stealthTag, claimPub,
  /// encAmount68). Throws on low-order/invalid recipient keys.
  (Uint8List, Uint8List, Uint8List, Uint8List) stealthSendFields({
    required Uint8List ephemeralSk,
    required Uint8List recipientEdPub,
    required String recipientAddr,
    required int amount,
    required Uint8List blinding,
    required Uint8List nonce,
  }) =>
      using((alloc) {
        final ephPub = alloc<Uint8>(32);
        final tag = alloc<Uint8>(16);
        final claimPub = alloc<Uint8>(32);
        final encAmount = alloc<Uint8>(68);
        final status = _stealthSendFields(
          _copyBytes(ephemeralSk, alloc),
          _copyBytes(recipientEdPub, alloc),
          recipientAddr.toNativeUtf8(allocator: alloc),
          amount,
          _copyBytes(blinding, alloc),
          _copyBytes(nonce, alloc),
          ephPub,
          tag,
          claimPub,
          encAmount,
        );
        if (status != 0) _throw(status);
        return (
          Uint8List.fromList(ephPub.asTypedList(32)),
          Uint8List.fromList(tag.asTypedList(16)),
          Uint8List.fromList(claimPub.asTypedList(32)),
          Uint8List.fromList(encAmount.asTypedList(68)),
        );
      });

  /// Recipient-side scan of one output: (amount, blinding,
  /// claimSecret) on a tag match + successful decrypt, else null
  /// (including low-order ephemeral keys — scanning skips what
  /// is not ours, like the C++ loop did).
  (int, Uint8List, Uint8List)? stealthScanOne({
    required Uint8List viewSk,
    required Uint8List ephPub,
    required Uint8List stealthTag,
    required Uint8List encAmount,
  }) =>
      using((alloc) {
        final amount = alloc<Uint64>();
        final blinding = alloc<Uint8>(32);
        final claimSecret = alloc<Uint8>(32);
        final status = _stealthScanOne(
          _copyBytes(viewSk, alloc),
          _copyBytes(ephPub, alloc),
          _copyBytes(stealthTag, alloc),
          _copyBytes(encAmount, alloc),
          encAmount.length,
          amount,
          blinding,
          claimSecret,
        );
        if (status == 0) return null;
        if (status != 1) _throw(status);
        return (
          amount.value,
          Uint8List.fromList(blinding.asTypedList(32)),
          Uint8List.fromList(claimSecret.asTypedList(32)),
        );
      });

  // ── pvac_ser validation gate (PVAC glue plan item 3) ─────────
  // Typed failures throw OctraRustCoreException (-120..-126);
  // the helper layer (lib/utils/pvac_ser.dart) converts them to
  // PvacSerException and owns the Dart fallback.

  /// Validates a pvac_ser cipher for [profile]
  /// ('legacy' | 'extended'); returns its version. The Dec 5
  /// gate: wrong-profile versions throw instead of reaching a
  /// stack that would silently mis-decode them.
  int pvacValidateCipher(Uint8List raw, String profile) =>
      using((alloc) {
        final version = alloc<Uint8>();
        final status = _pvacValidateCipher(
          _copyBytes(raw, alloc),
          raw.length,
          profile == 'extended' ? 1 : 0,
          version,
        );
        if (status != 0) _throw(status);
        return version.value;
      });

  /// Validates a pvac_ser pubkey (raw or compress-packed);
  /// returns (version, compressed).
  (int, bool) pvacValidatePubkey(Uint8List raw) => using((alloc) {
        final version = alloc<Uint8>();
        final compressed = alloc<Uint8>();
        final status = _pvacValidatePubkey(
          _copyBytes(raw, alloc),
          raw.length,
          version,
          compressed,
        );
        if (status != 0) _throw(status);
        return (version.value, compressed.value != 0);
      });
}
