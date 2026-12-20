import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, min;
import 'dart:typed_data' show ByteData, BytesBuilder, Uint8List;

import 'package:bip39/bip39.dart' as bip39;
import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'address.dart';
import 'native/octra_core_bridge.dart';
import 'native/octra_rust_core.dart';
import 'native/pvac_worker.dart';
import 'rpc.dart';
import 'models.dart';
import 'pvac_capability.dart';
import 'tx_signing.dart';
import 'utils/derivation.dart' as crypto_utils;
import 'utils/circle_bridge_policy.dart';
import 'utils/circle_sealed.dart';
import 'utils/ed25519.dart';
import 'utils/eth_address.dart';
import 'utils/pvac_ser.dart';
import 'utils/vault.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class WalletController extends ChangeNotifier {
  final _storage = const FlutterSecureStorage();

  static const String _mainnetRpcUrl = 'https://octra.network';
  static const String _legacyMainnetRpcUrl = 'http://46.101.86.250:8080';
  static const String _mainnetExplorerUrl = 'https://octrascan.io';
  static const String _legacyDevnetRpcUrl = 'http://165.227.225.79:8080';
  static const String _devnetRpcUrl = 'https://devnet.octrascan.io';
  static const String _devnetExplorerUrl = 'https://devnet.octrascan.io';

  // Security — sync cache populated during init(); async getters for legacy callers
  bool _hasPinCache = false;
  bool _securityEnabledCache = false;
  bool _vaultEncryptedCache = false;
  bool _vaultUnlockedCache = false;
  String? _vaultModeCache;
  String? _vaultBlobCache;
  String? _vaultSaltCache;
  SecretKey? _vaultKeyCache;
  bool get hasPinSync => _hasPinCache;
  bool get securityEnabledSync => _securityEnabledCache;
  bool get vaultUnlockedSync => _vaultUnlockedCache;

  bool _biometricEnabledCache = false;
  bool get biometricEnabledSync => _biometricEnabledCache;

  /// Last selected wallet address (public data, safe to show on the lock
  /// screen before unlock).
  String? _lastWalletAddressCache;
  String? get lastWalletAddressSync => _lastWalletAddressCache;

  /// Auto-lock delay in seconds: 0 = lock as soon as the app returns from
  /// the background, -1 = never. Default 60.
  int _autoLockSecondsCache = 60;
  int get autoLockSecondsSync => _autoLockSecondsCache;

  Future<void> setAutoLockSeconds(int seconds) async {
    _autoLockSecondsCache = seconds;
    await _storage.write(key: 'auto_lock_seconds', value: '$seconds');
    notifyListeners();
  }

  /// Hide-balances privacy toggle (v1.4.1): when on, balance amounts
  /// across Home, Portfolio and the token lists render as bullets so
  /// the wallet can be opened on shared screens. Display-only.
  bool _hideBalancesCache = false;
  bool get hideBalancesSync => _hideBalancesCache;

  Future<void> setHideBalances(bool hide) async {
    _hideBalancesCache = hide;
    await _storage.write(key: 'hide_balances', value: '$hide');
    notifyListeners();
  }

  /// Addresses whose recovery backup the user has confirmed saving
  /// (v1.4.1 backup reminder). Confirming one wallet also confirms
  /// every other wallet sharing its seed phrase (derived accounts),
  /// and a derived account added later inherits a confirmed seed.
  final Set<String> _backupConfirmedAddresses = {};

  bool backupConfirmedSync(String address) =>
      _backupConfirmedAddresses.contains(address);

  /// True when the active wallet holds a secret the user could lose
  /// (any non-watch wallet) and its backup was never confirmed.
  bool get activeWalletNeedsBackupSync {
    final w = currentWallet;
    if (w == null || w.privateKeyBase64.isEmpty) return false;
    return !_backupConfirmedAddresses.contains(w.address);
  }

  Future<void> _persistBackupConfirmed() async {
    await _storage.write(
      key: 'backup_confirmed_addresses',
      value: jsonEncode(_backupConfirmedAddresses.toList()),
    );
  }

  Future<void> markBackupConfirmed(String address) async {
    final target = wallets.where((w) => w.address == address).firstOrNull;
    _backupConfirmedAddresses.add(address);
    final mnemonic = target?.mnemonic;
    if (mnemonic != null) {
      for (final w in wallets) {
        if (w.mnemonic == mnemonic) _backupConfirmedAddresses.add(w.address);
      }
    }
    await _persistBackupConfirmed();
    notifyListeners();
  }

  /// Factory reset: erases every locally stored secret and setting and
  /// returns the controller to a fresh-install state. Backs the lock
  /// screen's "restore with seed phrase" recovery path.
  Future<void> wipeAllData() async {
    await _storage.deleteAll();
    wallets = [];
    currentWallet = null;
    _hasPinCache = false;
    _securityEnabledCache = false;
    _vaultEncryptedCache = false;
    _vaultUnlockedCache = false;
    _vaultModeCache = null;
    _vaultBlobCache = null;
    _vaultSaltCache = null;
    _vaultKeyCache = null;
    _biometricEnabledCache = false;
    _lastWalletAddressCache = null;
    _autoLockSecondsCache = 60;
    _hideBalancesCache = false;
    _backupConfirmedAddresses.clear();
    _networkProfileCache = 'mainnet';
    _mainnetRpcBaseUrlCache = _mainnetRpcUrl;
    _mainnetExplorerBaseUrlCache = _mainnetExplorerUrl;
    _devnetRpcBaseUrlCache = _devnetRpcUrl;
    _devnetExplorerBaseUrlCache = _devnetExplorerUrl;
    nonce = 0;
    publicBalance = 0.0;
    encryptedBalance = 0.0;
    encryptedRaw = 0;
    pendingPrivateTransfers = [];
    history = [];
    tokens = [];
    notifyListeners();
  }

  bool get hasStoredVaultSync =>
      _vaultEncryptedCache || _vaultBlobCache != null;
  bool get vaultProtectedByPinSync =>
      _vaultEncryptedCache && _vaultModeCache == 'pin';
  String _networkProfileCache = 'mainnet';
  String _mainnetRpcBaseUrlCache = _mainnetRpcUrl;
  String _mainnetExplorerBaseUrlCache = _mainnetExplorerUrl;
  String _devnetRpcBaseUrlCache = _devnetRpcUrl;
  String _devnetExplorerBaseUrlCache = _devnetExplorerUrl;
  bool get isDevnetSync => _networkProfileCache == 'devnet';
  bool get isMainnetSync => _networkProfileCache != 'devnet';

  /// Historical network-name default, used only until the connected
  /// node answers the capability probe (or when it never does — an
  /// old node without the v3 methods).
  String get _pvacFallbackProfile => isDevnetSync ? 'extended' : 'legacy';

  /// Capability answers cached per endpoint URL. Node answers are
  /// kept for the session (a node does not change generation under
  /// a running app); fallback answers expire quickly so a node that
  /// was briefly unreachable gets re-probed.
  final Map<String, PvacNodeCapability> _pvacCapabilityByEndpoint = {};
  final Map<String, DateTime> _pvacCapabilityAt = {};
  final Map<String, Future<PvacNodeCapability>>
      _pvacCapabilityInFlight = {};

  /// The capability answer for the current endpoint, if probed yet.
  PvacNodeCapability? get pvacCapability =>
      _pvacCapabilityByEndpoint[rpcBaseUrlSync];

  /// PVAC key profile for the connected node. Both stacks ship in
  /// the native core; every privacy operation routes through this.
  /// Since mainnet upgraded to the v3 node generation the profile
  /// follows the node's own capability answer (see
  /// [refreshPvacCapability]), not the network name — the name is
  /// only the pre-probe / no-answer fallback.
  String get activePvacProfile =>
      pvacCapability?.profile ?? _pvacFallbackProfile;

  void _syncPvacProfile() {
    pvacWorker.pvacProfile = activePvacProfile;
  }

  /// Probes the connected node for its PVAC generation and caches
  /// the answer per endpoint. `octra_runtimeVersion` first; when it
  /// is missing or inconclusive, `octra_pvacMigrationStatus` (for
  /// the current wallet, or a well-known empty probe address when
  /// no wallet is loaded — read-only either way). Never throws:
  /// no answer means the network-name fallback.
  Future<PvacNodeCapability> refreshPvacCapability({
    bool force = false,
  }) {
    final endpoint = rpcBaseUrlSync;
    final cached = _pvacCapabilityByEndpoint[endpoint];
    final cachedAt = _pvacCapabilityAt[endpoint];
    if (!force && cached != null && cachedAt != null) {
      final age = DateTime.now().difference(cachedAt);
      if (cached.fromNode || age < const Duration(seconds: 60)) {
        return Future.value(cached);
      }
    }
    final inFlight = _pvacCapabilityInFlight[endpoint];
    if (inFlight != null) return inFlight;
    final client = rpc;
    final fallback = _pvacFallbackProfile;
    final probeAddress = currentWallet?.address ??
        'oct11111111111111111111111111111111111111111111';
    final future = () async {
      Map<String, dynamic>? runtime;
      Map<String, dynamic>? migration;
      try {
        final res = await client.rpcCall('octra_runtimeVersion', []);
        final result = client.rpcResult(res);
        if (result is Map) runtime = Map<String, dynamic>.from(result);
      } catch (e) {
        debugPrint('PVAC capability runtime probe failed: $e');
      }
      var capability = pvacCapabilityFromNode(
        runtimeVersion: runtime,
        fallbackProfile: fallback,
      );
      if (!capability.fromNode) {
        try {
          final res = await client
              .rpcCall('octra_pvacMigrationStatus', [probeAddress]);
          final result = client.rpcResult(res);
          if (result is Map) {
            migration = Map<String, dynamic>.from(result);
          }
        } catch (e) {
          debugPrint('PVAC capability migration probe failed: $e');
        }
        capability = pvacCapabilityFromNode(
          runtimeVersion: runtime,
          migrationStatus: migration,
          fallbackProfile: fallback,
        );
      }
      // Only cache if the endpoint is still the one we probed; a
      // network switch mid-probe must not poison the new endpoint.
      _pvacCapabilityByEndpoint[endpoint] = capability;
      _pvacCapabilityAt[endpoint] = DateTime.now();
      if (endpoint == rpcBaseUrlSync) {
        _syncPvacProfile();
        notifyListeners();
      }
      return capability;
    }();
    _pvacCapabilityInFlight[endpoint] = future;
    future.whenComplete(() => _pvacCapabilityInFlight.remove(endpoint));
    return future;
  }
  /// Signing-profile answers cached per endpoint + network
  /// profile, mirroring the PVAC capability cache: a node's answer
  /// is kept for the session, a no-answer fallback expires quickly
  /// so a briefly unreachable node gets re-probed. Refusals are
  /// never cached — every send re-checks a mismatched endpoint.
  final Map<String, TxSigningDecision> _txSigningByEndpoint = {};
  final Map<String, DateTime> _txSigningAt = {};
  final Map<String, Future<TxSigningDecision>> _txSigningInFlight = {};

  /// The signing decision for the current endpoint, if probed yet.
  TxSigningDecision? get currentTxSigningDecision =>
      _txSigningByEndpoint['$rpcBaseUrlSync|$_networkProfileCache'];

  /// Probes the connected node (`octra_runtimeVersion`) for its
  /// transaction signing profile and resolves it against the
  /// wallet pin. Throws [TxSigningRefusal] when the endpoint
  /// reports a different chain/domain, or when mainnet does not
  /// report the opening profile — signing must not proceed then.
  /// Every transaction signature routes through this (see
  /// [_signTxPayload], the single choke point for transfers,
  /// program/circle ops, key_switch, bridge, swap, private ops,
  /// bridge runtime writes, agent and Studio sends).
  Future<TxSigningDecision> refreshTxSigningDecision({
    bool force = false,
  }) {
    final endpoint = rpcBaseUrlSync;
    final profile = _networkProfileCache;
    final key = '$endpoint|$profile';
    final cached = _txSigningByEndpoint[key];
    final cachedAt = _txSigningAt[key];
    if (!force && cached != null && cachedAt != null) {
      final age = DateTime.now().difference(cachedAt);
      if (cached.fromNode || age < const Duration(seconds: 60)) {
        return Future.value(cached);
      }
    }
    final inFlight = _txSigningInFlight[key];
    if (inFlight != null) return inFlight;
    final client = rpc;
    final pin = profile == 'devnet'
        ? (chainId: kDevnetChainId, domain: kDevnetSigningDomain)
        : (chainId: kMainnetChainId, domain: kMainnetSigningDomain);
    final future = () async {
      Map<String, dynamic>? runtime;
      try {
        final res = await client.rpcCall('octra_runtimeVersion', []);
        final result = client.rpcResult(res);
        if (result is Map) runtime = Map<String, dynamic>.from(result);
      } catch (e) {
        debugPrint('Tx signing profile probe failed: $e');
      }
      // Throws TxSigningRefusal on mismatch / mainnet without the
      // opening profile; refusals are deliberately not cached.
      final decision = txSigningDecision(
        runtimeVersion: runtime,
        pinChainId: pin.chainId,
        pinDomain: pin.domain,
      );
      // Only cache under the endpoint/profile we probed; a network
      // switch mid-probe must not poison the new endpoint.
      _txSigningByEndpoint[key] = decision;
      _txSigningAt[key] = DateTime.now();
      if (key == '$rpcBaseUrlSync|$_networkProfileCache') {
        notifyListeners();
      }
      return decision;
    }();
    _txSigningInFlight[key] = future;
    future.whenComplete(() => _txSigningInFlight.remove(key));
    return future;
  }

  String get networkProfileSync => _networkProfileCache;
  String get activeNetworkLabelSync => isDevnetSync ? 'Devnet' : 'Mainnet';
  String get mainnetRpcBaseUrlSync => _mainnetRpcBaseUrlCache;
  String get mainnetExplorerBaseUrlSync => _mainnetExplorerBaseUrlCache;
  String get devnetRpcBaseUrlSync => _devnetRpcBaseUrlCache;
  String get devnetExplorerBaseUrlSync => _devnetExplorerBaseUrlCache;
  String get rpcBaseUrlSync =>
      isDevnetSync ? _devnetRpcBaseUrlCache : _mainnetRpcBaseUrlCache;
  String get explorerBaseUrlSync =>
      isDevnetSync ? _devnetExplorerBaseUrlCache : _mainnetExplorerBaseUrlCache;
  Future<bool> get hasPin async => _hasPinCache;
  Future<bool> get isSecurityEnabled async => _securityEnabledCache;

  Future<void> setSecurityEnabled(bool enabled) async {
    // PIN lock is mandatory; retain the stored flag for compatibility but
    // never allow security to be disabled while a PIN is configured.
    final effective = _hasPinCache || enabled;
    await _storage.write(key: 'security_enabled', value: effective.toString());
    _securityEnabledCache = effective;
    notifyListeners();
  }

  // webcli retired its plain-HTTP IP defaults: mainnet moved to
  // https://octra.network and devnet to https://devnet.octrascan.io/rpc
  // (upstream wallet.hpp migrates http://165.227.225.79:8080 the same way);
  // rewrite the old endpoints wherever they were stored or entered.
  static String _migrateLegacyRpcUrl(String url) {
    final trimmed = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    if (trimmed == _legacyMainnetRpcUrl) return _mainnetRpcUrl;
    if (trimmed == _legacyDevnetRpcUrl) return _devnetRpcUrl;
    return url;
  }

  Future<void> setNetworkProfile(
    String profile, {
    String? rpcUrl,
    String? explorerUrl,
  }) async {
    final normalizedProfile = profile == 'devnet' ? 'devnet' : 'mainnet';
    final nextRpcUrl = _migrateLegacyRpcUrl((rpcUrl ?? '').trim());
    final nextExplorerUrl = (explorerUrl ?? '').trim();
    final previousClient = rpc;

    _networkProfileCache = normalizedProfile;
    if (normalizedProfile == 'devnet') {
      if (nextRpcUrl.isNotEmpty) {
        _devnetRpcBaseUrlCache = nextRpcUrl;
      }
      if (nextExplorerUrl.isNotEmpty) {
        _devnetExplorerBaseUrlCache = nextExplorerUrl;
      }
    } else {
      if (nextRpcUrl.isNotEmpty) {
        _mainnetRpcBaseUrlCache = nextRpcUrl;
      }
      if (nextExplorerUrl.isNotEmpty) {
        _mainnetExplorerBaseUrlCache = nextExplorerUrl;
      }
    }

    rpc = RpcClient(baseUrl: rpcBaseUrlSync);
    _syncPvacProfile();
    // Re-probe the new endpoint's PVAC generation in the background;
    // privacy flows await the same probe before acting.
    unawaited(refreshPvacCapability());
    await _storage.write(key: 'network_profile', value: _networkProfileCache);
    await _storage.write(
        key: 'mainnet_rpc_base_url', value: _mainnetRpcBaseUrlCache);
    await _storage.write(
        key: 'mainnet_explorer_base_url', value: _mainnetExplorerBaseUrlCache);
    await _storage.write(
        key: 'devnet_rpc_base_url', value: _devnetRpcBaseUrlCache);
    await _storage.write(
        key: 'devnet_explorer_base_url', value: _devnetExplorerBaseUrlCache);
    await _storage.write(key: 'rpc_base_url', value: rpcBaseUrlSync);
    await _storage.write(key: 'explorer_base_url', value: explorerBaseUrlSync);
    previousClient.close();
    // Pending claims and bridge history are stored per network profile, so
    // reload them for the profile just selected. Nothing is discarded on a
    // switch — the other profile's records stay stored under their own key.
    await loadPendingClaims();
    await loadBridgeHistory();
    notifyListeners();
  }

  /// Upstream-aligned passcode rules (webcli): 8–64 characters;
  /// under 15 characters it must mix a letter, a digit and a
  /// special character. Returns a user-facing error, or null when
  /// the passcode is acceptable. Applies to NEW passcodes only —
  /// existing PINs keep working for unlock.
  static String? passcodeError(String value) {
    if (value.length < 8) return 'Use at least 8 characters';
    if (value.length > 64) return 'Use at most 64 characters';
    if (value.length < 15) {
      final hasLetter = value.contains(RegExp(r'[A-Za-z]'));
      final hasDigit = value.contains(RegExp(r'[0-9]'));
      final hasSpecial = value.contains(RegExp(r'[^A-Za-z0-9]'));
      if (!hasLetter || !hasDigit || !hasSpecial) {
        return 'Under 15 characters, mix a letter, a digit and a '
            'symbol — or use 15+ characters';
      }
    }
    return null;
  }

  /// 'passphrase' when the current passcode was set under the new
  /// rules, 'pin4' or null for legacy/short PINs. The lock screen
  /// uses this hint to pick its entry mode; it is not a secret.
  Future<String?> pinKind() => _storage.read(key: 'pin_kind');

  Future<void> setPin(String pin) async {
    _hasPinCache = true;
    await _storage.write(key: 'pin_configured', value: 'true');
    await _storage.write(
        key: 'pin_kind',
        value: (pin.length == 4 &&
                pin.codeUnits.every((u) => u >= 48 && u <= 57))
            ? 'pin4'
            : 'passphrase');
    await _storePinVerifier(pin);
    await _storage.delete(key: 'user_pin');
    await setSecurityEnabled(true);
    if (_vaultUnlockedCache) {
      await _rekeyVaultWithPin(pin);
    }
    // The vault key changed with the PIN — refresh the biometric copy so
    // fingerprint unlock keeps working with the new key.
    if (_biometricEnabledCache &&
        _vaultUnlockedCache &&
        _vaultKeyCache != null) {
      await _storeBiometricKeyCopy();
    }
    notifyListeners();
  }

  Future<bool> checkPin(String pin) async {
    return unlockVault(pin);
  }

  List<Wallet> wallets = [];
  Wallet? currentWallet;

  RpcClient rpc = RpcClient();
  final OctraCoreBridge nativeCore = createOctraCoreBridge();
  final PvacWorker pvacWorker = PvacWorker();

  // State
  double publicBalance = 0.0;
  int nonce = 0;

  // Encrypted State
  double encryptedBalance = 0.0;
  int encryptedRaw = 0;
  List<dynamic> pendingPrivateTransfers = [];

  // History
  List<Map<String, dynamic>> history = [];
  String? historyWalletAddress;
  List<Map<String, dynamic>> tokens = [];
  final Map<String, Map<String, String>> _tokenMetaCache = {};
  final Map<String, Map<String, dynamic>> _feeCache = {};
  final Set<String> _pvacRegistrationInFlight = {};
  final Map<String, DateTime> _pvacRegistrationFailedAt = {};
  final Map<String, DateTime> _pvacRegistrationCache = {};
  DateTime? _feeCacheAt;
  int _refreshSerial = 0;
  bool isLoading = false;
  bool isPvacBusy = false;
  String? pvacStatus;
  String? pvacStatusHint;
  int _pvacBusyCount = 0;

  /// PVAC key state for the current wallet + network, surfaced on the
  /// Home private-balance card and the menu: 'unknown' | 'checking' |
  /// 'ready' | 'setup' (not registered yet) | 'conflict' (a different
  /// seed's key is on-chain) | 'migration' (legacy PVAC state on an
  /// extended node — guided stop, see pvacLegacyMigrationGuidance).
  /// Set by [ensurePvacRegistered] at every
  /// outcome; scoped so a wallet or network switch never shows a
  /// stale state.
  String pvacKeyState = 'unknown';
  String _pvacKeyStateScope = '';

  String get _pvacScope =>
      '${currentWallet?.address ?? ''}_$networkProfileSync';

  bool get pvacKeyStateIsCurrent =>
      currentWallet != null && _pvacKeyStateScope == _pvacScope;

  void _setPvacKeyState(String state) {
    _pvacKeyStateScope = _pvacScope;
    if (pvacKeyState == state) return;
    pvacKeyState = state;
    notifyListeners();
  }

  Future<bool>? _pvacProbeFuture;

  /// Lightweight, no-write probe of the PVAC key state for the UI.
  /// Safe to call on every refresh: it no-ops when the state for the
  /// current wallet + network is already known, and the 5-minute
  /// registration cache makes repeat probes cheap.
  void probePvacKeyState() {
    final wallet = currentWallet;
    if (wallet == null || !nativeCore.isAvailable) return;
    if (pvacKeyStateIsCurrent && pvacKeyState != 'unknown') return;
    if (_pvacProbeFuture != null) return;
    _setPvacKeyState('checking');
    final future = ensurePvacRegisteredShared(
      wallet: wallet,
      checkOnly: true,
      showProgress: false,
    );
    _pvacProbeFuture = future;
    future.whenComplete(() {
      if (identical(_pvacProbeFuture, future)) _pvacProbeFuture = null;
      if (pvacKeyState == 'checking') _setPvacKeyState('unknown');
    });
  }

  // Portfolio / price data
  double octPrice = 0.0;
  double priceChange24h = 0.0;
  List<List<double>> priceHistory = []; // [[timestamp_ms, usd], ...]
  Map<String, double> walletPublicBalances = {}; // address -> OCT balance
  bool isPriceFetching = false;
  DateTime? _priceFetchedAt;

  bool get hasWallet => currentWallet != null;

  /// INITIALIZATION
  Future<void> init() async {
    final pinFuture = _storage.read(key: 'pin_configured');
    final legacyPinFuture = _storage.containsKey(key: 'user_pin');
    final secFuture = _storage.read(key: 'security_enabled');
    final vaultFuture = _storage.read(key: 'wallet_vault');
    final legacyFuture = _storage.read(key: 'wallets');
    final networkFuture = _storage.read(key: 'network_profile');
    final mainnetRpcFuture = _storage.read(key: 'mainnet_rpc_base_url');
    final mainnetExplorerFuture =
        _storage.read(key: 'mainnet_explorer_base_url');
    final devnetRpcFuture = _storage.read(key: 'devnet_rpc_base_url');
    final devnetExplorerFuture = _storage.read(key: 'devnet_explorer_base_url');
    final legacyRpcFuture = _storage.read(key: 'rpc_base_url');
    final legacyExplorerFuture = _storage.read(key: 'explorer_base_url');
    _hasPinCache = (await pinFuture) == 'true' || await legacyPinFuture;
    await secFuture;
    _securityEnabledCache = _hasPinCache;
    _biometricEnabledCache =
        (await _storage.read(key: 'biometric_enabled')) == 'true';
    _lastWalletAddressCache = await _storage.read(key: 'last_selected_wallet');
    _autoLockSecondsCache =
        int.tryParse(await _storage.read(key: 'auto_lock_seconds') ?? '') ?? 60;
    _hideBalancesCache =
        (await _storage.read(key: 'hide_balances')) == 'true';
    final backupRaw = await _storage.read(key: 'backup_confirmed_addresses');
    if (backupRaw != null) {
      try {
        final decoded = jsonDecode(backupRaw);
        if (decoded is List) {
          _backupConfirmedAddresses
              .addAll(decoded.whereType<String>());
        }
      } catch (_) {
        // Corrupt preference blob: treat as nothing confirmed.
      }
    }
    _networkProfileCache =
        (await networkFuture) == 'devnet' ? 'devnet' : 'mainnet';
    final rawStoredMainnetRpc = (await mainnetRpcFuture)?.trim();
    final storedMainnetRpc = rawStoredMainnetRpc == null
        ? null
        : _migrateLegacyRpcUrl(rawStoredMainnetRpc);
    final storedMainnetExplorer = (await mainnetExplorerFuture)?.trim();
    final rawStoredDevnetRpc = (await devnetRpcFuture)?.trim();
    final storedDevnetRpc = rawStoredDevnetRpc == null
        ? null
        : _migrateLegacyRpcUrl(rawStoredDevnetRpc);
    final storedDevnetExplorer = (await devnetExplorerFuture)?.trim();
    final rawLegacyRpcUrl = (await legacyRpcFuture)?.trim();
    final legacyRpcUrl =
        rawLegacyRpcUrl == null ? null : _migrateLegacyRpcUrl(rawLegacyRpcUrl);
    final legacyExplorerUrl = (await legacyExplorerFuture)?.trim();

    _mainnetRpcBaseUrlCache = storedMainnetRpc?.isNotEmpty == true
        ? storedMainnetRpc!
        : _mainnetRpcUrl;
    _mainnetExplorerBaseUrlCache = storedMainnetExplorer?.isNotEmpty == true
        ? storedMainnetExplorer!
        : _mainnetExplorerUrl;
    _devnetRpcBaseUrlCache =
        storedDevnetRpc?.isNotEmpty == true ? storedDevnetRpc! : _devnetRpcUrl;
    _devnetExplorerBaseUrlCache = storedDevnetExplorer?.isNotEmpty == true
        ? storedDevnetExplorer!
        : _devnetExplorerUrl;

    if (legacyRpcUrl?.isNotEmpty == true && storedMainnetRpc == null) {
      _mainnetRpcBaseUrlCache = legacyRpcUrl!;
    }
    if (legacyExplorerUrl?.isNotEmpty == true &&
        storedMainnetExplorer == null) {
      _mainnetExplorerBaseUrlCache = legacyExplorerUrl!;
    }

    if (_networkProfileCache == 'devnet') {
      if (storedDevnetRpc == null && legacyRpcUrl?.isNotEmpty == true) {
        _devnetRpcBaseUrlCache = legacyRpcUrl!;
      }
      if (storedDevnetExplorer == null &&
          legacyExplorerUrl?.isNotEmpty == true) {
        _devnetExplorerBaseUrlCache = legacyExplorerUrl!;
      }
    }

    rpc = RpcClient(baseUrl: rpcBaseUrlSync);
    unawaited(refreshPvacCapability());
    await _storage.write(
        key: 'mainnet_rpc_base_url', value: _mainnetRpcBaseUrlCache);
    await _storage.write(
        key: 'mainnet_explorer_base_url', value: _mainnetExplorerBaseUrlCache);
    await _storage.write(
        key: 'devnet_rpc_base_url', value: _devnetRpcBaseUrlCache);
    await _storage.write(
        key: 'devnet_explorer_base_url', value: _devnetExplorerBaseUrlCache);
    _vaultBlobCache = await vaultFuture;
    _vaultEncryptedCache =
        _vaultBlobCache != null && _vaultBlobCache!.isNotEmpty;
    _vaultModeCache = _vaultEncryptedCache
        ? (decodeVaultEnvelope(_vaultBlobCache!)?.mode ?? 'device')
        : null;
    _vaultSaltCache = _vaultEncryptedCache
        ? decodeVaultEnvelope(_vaultBlobCache!)?.saltB64
        : null;
    final legacyJson = await legacyFuture;
    if (!_vaultEncryptedCache && legacyJson != null && legacyJson.isNotEmpty) {
      final list = jsonDecode(legacyJson) as List<dynamic>;
      wallets = await _repairWalletList(
        list
            .whereType<Map>()
            .map((e) => Wallet.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
      currentWallet = wallets.isEmpty ? null : wallets.first;
      await _persistVault(mode: 'device');
      await _storage.delete(key: 'wallets');
      if (currentWallet != null) {
        await _storage.write(
            key: 'last_selected_wallet', value: currentWallet!.address);
      }
    } else if (_vaultEncryptedCache &&
        _vaultModeCache == 'device' &&
        !_hasPinCache) {
      await loadWallets();
    }
  }

  Future<void> loadWallets() async {
    try {
      if (_vaultBlobCache != null && _vaultBlobCache!.isNotEmpty) {
        final envelope = decodeVaultEnvelope(_vaultBlobCache!);
        if (envelope == null) {
          throw StateError('Invalid wallet vault format');
        }
        final secretKey = await _resolveVaultKeyForUnlock(envelope);
        final clear = await decryptTextWithKey(envelope.blobB64, secretKey);
        final List<dynamic> list = jsonDecode(clear);
        wallets = await _repairWalletList(
          list
              .whereType<Map>()
              .map((e) => Wallet.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
        );
        _vaultUnlockedCache = true;
        _vaultKeyCache = secretKey;
        _vaultModeCache = envelope.mode;
        _vaultSaltCache = envelope.saltB64;
        if (wallets.isNotEmpty) {
          final lastAddr = await _storage.read(key: 'last_selected_wallet');
          if (lastAddr != null && wallets.any((w) => w.address == lastAddr)) {
            currentWallet = wallets.firstWhere((w) => w.address == lastAddr);
          } else {
            currentWallet = wallets.first;
          }
          refresh();
          registerCurrentPvacInBackground();
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint("Error loading wallets: $e");
    }
  }

  Future<void> _saveWallets() async {
    try {
      if (!_vaultUnlockedCache || _vaultKeyCache == null) {
        if (_vaultBlobCache == null || _vaultBlobCache!.isEmpty) {
          await _persistVault(mode: 'device');
          return;
        }
        throw StateError('Wallet vault is locked');
      }
      await _persistVault();
    } catch (e) {
      debugPrint("Error saving wallets: $e");
    }
  }

  Future<void> _persistVault({String? mode}) async {
    final data = jsonEncode(wallets.map((w) => w.toJson()).toList());
    final effectiveMode =
        mode ?? _vaultModeCache ?? (_hasPinCache ? 'pin' : 'device');
    SecretKey key;
    String? saltB64 = _vaultSaltCache;

    if (effectiveMode == 'pin') {
      if (saltB64 == null || saltB64.isEmpty) {
        final salt = randomBytes(16);
        saltB64 = base64Encode(salt);
      }
      if (_vaultKeyCache == null) {
        throw StateError('Missing in-memory PIN key for vault encryption');
      }
      key = _vaultKeyCache!;
      _vaultModeCache = 'pin';
      _vaultSaltCache = saltB64;
      await _storage.delete(key: 'wallet_vault_secret');
    } else {
      final secretB64 = await _storage.read(key: 'wallet_vault_secret');
      final secret = secretB64 == null || secretB64.isEmpty
          ? randomBytes(32)
          : base64Decode(secretB64);
      if (secretB64 == null || secretB64.isEmpty) {
        await _storage.write(
          key: 'wallet_vault_secret',
          value: base64Encode(secret),
        );
      }
      key = SecretKey(secret);
      _vaultModeCache = 'device';
      _vaultSaltCache = null;
    }

    final blobB64 = await encryptTextWithKey(data, key);
    final envelope = WalletVaultEnvelope(
      version: 1,
      mode: _vaultModeCache ?? effectiveMode,
      blobB64: blobB64,
      saltB64: _vaultSaltCache,
    );
    _vaultBlobCache = encodeVaultEnvelope(envelope);
    _vaultEncryptedCache = true;
    _vaultKeyCache = key;
    _vaultUnlockedCache = true;
    await _storage.write(key: 'wallet_vault', value: _vaultBlobCache);
  }

  Future<SecretKey> _resolveVaultKeyForUnlock(
      WalletVaultEnvelope envelope) async {
    if (envelope.mode == 'pin') {
      final saltB64 = envelope.saltB64;
      if (saltB64 == null || saltB64.isEmpty) {
        throw StateError('Missing vault salt');
      }
      throw StateError('Pin required to unlock vault');
    }
    final secretB64 = await _storage.read(key: 'wallet_vault_secret');
    if (secretB64 == null || secretB64.isEmpty) {
      throw StateError('Missing device vault secret');
    }
    return SecretKey(base64Decode(secretB64));
  }

  Future<void> lockVault() async {
    if (!_vaultEncryptedCache) return;
    _vaultUnlockedCache = false;
    _vaultKeyCache = null;
    currentWallet = null;
    wallets = [];
    nonce = 0;
    publicBalance = 0.0;
    encryptedBalance = 0.0;
    encryptedRaw = 0;
    pendingPrivateTransfers = [];
    history = [];
    tokens = [];
    notifyListeners();
  }

  Future<void> _rekeyVaultWithPin(String pin) async {
    if (wallets.isEmpty && _vaultBlobCache == null) return;
    final salt = randomBytes(16);
    _vaultSaltCache = base64Encode(salt);
    _vaultModeCache = 'pin';
    _vaultKeyCache = await deriveVaultKeyFromPin(pin, salt);
    await _persistVault(mode: 'pin');
  }

  Future<void> _storePinVerifier(String pin) async {
    // v2 verifier: PBKDF2-HMAC-SHA256 — the same KDF that protects the
    // vault itself — so a leaked verifier cannot be brute-forced at raw
    // SHA-256 speeds. Legacy verifier keys are removed on write.
    final salt = randomBytes(16);
    final key = await deriveVaultKeyFromPin(pin, salt);
    final digest = await key.extractBytes();
    await _storage.write(
        key: 'pin_verifier_v2_salt', value: base64Encode(salt));
    await _storage.write(
        key: 'pin_verifier_v2_hash', value: base64Encode(digest));
    await _storage.delete(key: 'pin_verifier_salt');
    await _storage.delete(key: 'pin_verifier_hash');
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<bool> _checkPinVerifier(String pin) async {
    final v2Salt = await _storage.read(key: 'pin_verifier_v2_salt');
    final v2Hash = await _storage.read(key: 'pin_verifier_v2_hash');
    if (v2Salt != null &&
        v2Hash != null &&
        v2Salt.isNotEmpty &&
        v2Hash.isNotEmpty) {
      final key = await deriveVaultKeyFromPin(pin, base64Decode(v2Salt));
      final digest = await key.extractBytes();
      return _constantTimeEquals(digest, base64Decode(v2Hash));
    }
    // Legacy v1 verifier (single fast SHA-256) — still accepted once; the
    // caller upgrades it to v2 after a successful unlock.
    final saltB64 = await _storage.read(key: 'pin_verifier_salt');
    final hashB64 = await _storage.read(key: 'pin_verifier_hash');
    if (saltB64 == null ||
        hashB64 == null ||
        saltB64.isEmpty ||
        hashB64.isEmpty) {
      final legacyPin = await _storage.read(key: 'user_pin');
      if (legacyPin != null) return legacyPin == pin;
      return false;
    }
    final digest = crypto_hash.sha256.convert(utf8.encode(
      '$saltB64|$pin',
    ));
    return _constantTimeEquals(digest.bytes, base64Decode(hashB64));
  }

  // --- PIN brute-force throttling -------------------------------------------
  // Failed unlock attempts are counted in secure storage (so an app restart
  // does not reset them). From the 5th failure the vault refuses unlocks for
  // an escalating cooldown: 30s, 60s, 120s, 300s, then 900s.
  static const int _pinFreeAttempts = 5;

  Future<int> pinLockoutSecondsRemaining() async {
    final until =
        int.tryParse(await _storage.read(key: 'pin_lockout_until_ms') ?? '');
    if (until == null) return 0;
    final remaining = until - DateTime.now().millisecondsSinceEpoch;
    return remaining <= 0 ? 0 : (remaining / 1000).ceil();
  }

  Future<int> pinFailedAttempts() async {
    return int.tryParse(
            await _storage.read(key: 'pin_failed_attempts') ?? '') ??
        0;
  }

  Future<void> _recordPinFailure() async {
    final attempts = await pinFailedAttempts() + 1;
    await _storage.write(key: 'pin_failed_attempts', value: '$attempts');
    if (attempts >= _pinFreeAttempts) {
      const schedule = [30, 60, 120, 300, 900];
      var idx = attempts - _pinFreeAttempts;
      if (idx >= schedule.length) idx = schedule.length - 1;
      final until =
          DateTime.now().millisecondsSinceEpoch + schedule[idx] * 1000;
      await _storage.write(key: 'pin_lockout_until_ms', value: '$until');
    }
  }

  Future<void> _resetPinFailures() async {
    await _storage.delete(key: 'pin_failed_attempts');
    await _storage.delete(key: 'pin_lockout_until_ms');
  }

  // --- Biometric (fingerprint / face) unlock --------------------------------
  // Opt-in convenience: enabling stores a copy of the current vault key in
  // secure storage, released in-app only after a successful biometric
  // prompt — the same protection class as 'device' vault mode. The PIN
  // stays the root of trust; changing the PIN refreshes the copy, and
  // disabling deletes it.

  Future<void> _storeBiometricKeyCopy() async {
    final key = _vaultKeyCache;
    if (key == null) throw StateError('Vault is locked');
    final bytes = await key.extractBytes();
    await _storage.write(
        key: 'biometric_vault_key', value: base64Encode(bytes));
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    if (enabled) {
      if (!_vaultUnlockedCache) throw StateError('Unlock the vault first');
      await _storeBiometricKeyCopy();
      await _storage.write(key: 'biometric_enabled', value: 'true');
      _biometricEnabledCache = true;
    } else {
      await _storage.delete(key: 'biometric_vault_key');
      await _storage.write(key: 'biometric_enabled', value: 'false');
      _biometricEnabledCache = false;
    }
    notifyListeners();
  }

  Future<bool> get biometricOffered async =>
      (await _storage.read(key: 'biometric_offered')) == 'true';

  Future<void> markBiometricOffered() async {
    await _storage.write(key: 'biometric_offered', value: 'true');
  }

  Future<bool> unlockWithBiometricKey() async {
    try {
      if (!_biometricEnabledCache) return false;
      final b64 = await _storage.read(key: 'biometric_vault_key');
      if (b64 == null || b64.isEmpty) return false;
      final ok = await _openVaultWithKey(SecretKey(base64Decode(b64)));
      if (!ok) {
        // The copy no longer opens the vault (vault was re-created or the
        // PIN changed outside setPin): drop it instead of looping failures.
        await setBiometricEnabled(false);
      }
      return ok;
    } catch (e) {
      debugPrint('Biometric unlock error: $e');
      await setBiometricEnabled(false);
      return false;
    }
  }

  Future<bool> unlockVault(String pin) async {
    try {
      if (await pinLockoutSecondsRemaining() > 0) {
        return false;
      }
      if (!await _checkPinVerifier(pin)) {
        await _recordPinFailure();
        return false;
      }
      await _resetPinFailures();
      // Upgrade any legacy verifier (plaintext-era PIN or fast SHA-256) to
      // the PBKDF2 v2 verifier now that the PIN is known-good.
      final hasV2 = await _storage.containsKey(key: 'pin_verifier_v2_hash');
      if (!hasV2) {
        await _storePinVerifier(pin);
        await _storage.delete(key: 'user_pin');
      }
      if (_vaultBlobCache == null || _vaultBlobCache!.isEmpty) {
        final legacyJson = await _storage.read(key: 'wallets');
        if (legacyJson == null || legacyJson.isEmpty) {
          return true;
        }
        final List<dynamic> list = jsonDecode(legacyJson);
        wallets = await _repairWalletList(
          list
              .whereType<Map>()
              .map((e) => Wallet.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
        );
        currentWallet = wallets.isEmpty ? null : wallets.first;
        _vaultModeCache = 'pin';
        _vaultSaltCache ??= base64Encode(randomBytes(16));
        _vaultKeyCache =
            await deriveVaultKeyFromPin(pin, base64Decode(_vaultSaltCache!));
        await _persistVault(mode: 'pin');
        await _storage.delete(key: 'wallets');
        return true;
      }

      final envelope = decodeVaultEnvelope(_vaultBlobCache!);
      if (envelope == null) {
        return false;
      }
      late final SecretKey secretKey;
      if (envelope.mode == 'pin') {
        if (envelope.saltB64 == null || envelope.saltB64!.isEmpty) {
          return false;
        }
        secretKey =
            await deriveVaultKeyFromPin(pin, base64Decode(envelope.saltB64!));
      } else {
        secretKey = await _resolveVaultKeyForUnlock(envelope);
      }
      return await _openVaultWithKey(secretKey, pin: pin);
    } catch (e) {
      debugPrint("Vault unlock error: $e");
      return false;
    }
  }

  /// Decrypts the vault blob with [secretKey] and loads the wallets into
  /// memory. Shared by PIN unlock and biometric unlock. When [pin] is given
  /// and the vault still uses a device key, the vault is re-keyed to the PIN.
  Future<bool> _openVaultWithKey(SecretKey secretKey, {String? pin}) async {
    if (_vaultBlobCache == null || _vaultBlobCache!.isEmpty) return false;
    final envelope = decodeVaultEnvelope(_vaultBlobCache!);
    if (envelope == null) {
      return false;
    }
    final clear = await decryptTextWithKey(envelope.blobB64, secretKey);
    final List<dynamic> list = jsonDecode(clear);
    wallets = await _repairWalletList(
      list
          .whereType<Map>()
          .map((e) => Wallet.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
    _vaultUnlockedCache = true;
    _vaultKeyCache = secretKey;
    _vaultModeCache = envelope.mode;
    _vaultSaltCache = envelope.saltB64;
    if (pin != null && envelope.mode == 'device' && _hasPinCache) {
      await _rekeyVaultWithPin(pin);
    }
    if (wallets.isNotEmpty) {
      final lastAddr = await _storage.read(key: 'last_selected_wallet');
      if (lastAddr != null && wallets.any((w) => w.address == lastAddr)) {
        currentWallet = wallets.firstWhere((w) => w.address == lastAddr);
      } else {
        currentWallet = wallets.first;
      }
      _lastWalletAddressCache = currentWallet?.address;
    }
    notifyListeners();
    return true;
  }

  Future<void> selectWallet(Wallet w) async {
    final repaired = await _validatedWallet(w);
    _refreshSerial++;
    currentWallet = repaired;
    _clearWalletScopedState();
    final index = wallets.indexWhere((item) =>
        item.address == w.address ||
        item.privateKeyBase64 == w.privateKeyBase64);
    if (index != -1 && wallets[index].address != repaired.address) {
      wallets[index] = repaired;
      await _saveWallets();
    }
    await _storage.write(key: 'last_selected_wallet', value: repaired.address);
    await loadPendingClaims();
    await loadBridgeHistory();
    if (contacts.isEmpty) await loadContacts();
    notifyListeners();
    await refresh();
    registerCurrentPvacInBackground();
  }

  /// GENERATE NEW (Returns data for UI Backup first, DOES NOT SAVE YET)
  Future<Map<String, String>> generateNewWalletData() async {
    return await compute(_generateWalletWorker, null);
  }

  /// SAVE IMPORTED/GENERATED WALLET
  Future<void> addWallet(String address, String privateKeyBase64,
      [String? mnemonic, int accountIndex = 0]) async {
    final repairedInput = await _validatedWallet(Wallet(
      address: address,
      privateKeyBase64: privateKeyBase64,
      mnemonic: mnemonic?.isEmpty == true ? null : mnemonic,
      name: "Wallet ${wallets.length + 1}",
      accountIndex: accountIndex,
    ));
    address = repairedInput.address;
    privateKeyBase64 = repairedInput.privateKeyBase64;
    mnemonic = repairedInput.mnemonic;

    // Check duplicate
    if (wallets.any((w) => w.address == address)) {
      // Just switch to it
      _refreshSerial++;
      currentWallet = wallets.firstWhere((w) => w.address == address);
      _clearWalletScopedState();
    } else {
      final name = "Wallet ${wallets.length + 1}";
      final colors = [
        0xFF357AF6,
        0xFF32D74B,
        0xFFFF9F0A,
        0xFFFF375F,
        0xFFBF5AF2,
        0xFFFFD60A,
        0xFF64D2FF,
        0xFF8E8E93,
        0xFF007AFF,
        0xFF5856D6,
        0xFFFF2D55,
        0xFFAF52DE
      ];
      final color = colors[wallets.length % colors.length];

      final newWallet = Wallet(
          address: address,
          privateKeyBase64: privateKeyBase64,
          mnemonic: mnemonic,
          name: name,
          color: color,
          accountIndex: accountIndex);
      wallets.add(newWallet);
      _refreshSerial++;
      currentWallet = newWallet;
      _clearWalletScopedState();
      await _saveWallets();
      // A new account derived from an already-confirmed seed needs
      // no fresh backup reminder — the seed is the backup.
      if (mnemonic != null &&
          wallets.any((w) =>
              w.address != address &&
              w.mnemonic == mnemonic &&
              _backupConfirmedAddresses.contains(w.address))) {
        _backupConfirmedAddresses.add(address);
        await _persistBackupConfirmed();
      }
    }
    notifyListeners();
    await refresh();
    registerCurrentPvacInBackground();
  }

  /// Adds a watch-only wallet for [address]: balances and history
  /// work, but the wallet holds no keys and every signing path
  /// refuses. Returns false when the address fails the sanity
  /// check used across the app.
  Future<bool> addWatchWallet(String address) async {
    final clean = address.trim();
    if (!isPlausibleOctraAddress(clean)) {
      return false;
    }
    if (wallets.any((w) => w.address == clean)) {
      _refreshSerial++;
      currentWallet = wallets.firstWhere((w) => w.address == clean);
      _clearWalletScopedState();
      notifyListeners();
      await refresh();
      return true;
    }
    final colors = [
      0xFF357AF6, 0xFF32D74B, 0xFFFF9F0A, 0xFFFF375F, 0xFFBF5AF2,
      0xFFFFD60A, 0xFF64D2FF, 0xFF8E8E93, 0xFF007AFF, 0xFF5856D6,
      0xFFFF2D55, 0xFFAF52DE
    ];
    final watch = Wallet(
      address: clean,
      privateKeyBase64: '',
      name: 'Watch ${wallets.length + 1}',
      color: colors[wallets.length % colors.length],
      watchOnly: true,
    );
    wallets.add(watch);
    _refreshSerial++;
    currentWallet = watch;
    _clearWalletScopedState();
    await _saveWallets();
    notifyListeners();
    await refresh();
    return true;
  }

  /// Encrypted backup file (as text): every wallet in the vault,
  /// encrypted with a user passphrase using the vault's own KDF +
  /// AES-256-GCM. The envelope is self-describing JSON.
  Future<String> exportEncryptedBackup(String passphrase) async {
    final salt = randomBytes(16);
    final key = await deriveVaultKeyFromPin(passphrase, salt);
    final payload = jsonEncode({
      'kind': 'octra-wallet-backup',
      'version': 1,
      'wallets': wallets.map((w) => w.toJson()).toList(),
    });
    final blob = await encryptTextWithKey(payload, key);
    return encodeVaultEnvelope(WalletVaultEnvelope(
      version: 1,
      mode: 'backup',
      blobB64: blob,
      saltB64: base64Encode(salt),
    ));
  }

  /// Restores wallets from an encrypted backup made by
  /// [exportEncryptedBackup]. Existing addresses are skipped.
  /// Returns how many wallets were added. Throws on a wrong
  /// passphrase or a malformed backup.
  Future<int> importEncryptedBackup(
      String envelopeJson, String passphrase) async {
    final envelope = decodeVaultEnvelope(envelopeJson.trim());
    if (envelope == null || envelope.mode != 'backup' ||
        envelope.saltB64 == null) {
      throw StateError('That is not an Octra Wallet backup');
    }
    final key = await deriveVaultKeyFromPin(
        passphrase, base64Decode(envelope.saltB64!));
    final payload = await decryptTextWithKey(envelope.blobB64, key);
    final decoded = jsonDecode(payload);
    if (decoded is! Map || decoded['kind'] != 'octra-wallet-backup') {
      throw StateError('That is not an Octra Wallet backup');
    }
    var added = 0;
    for (final entry in (decoded['wallets'] as List? ?? const [])) {
      if (entry is! Map) continue;
      final wallet =
          Wallet.fromJson(Map<String, dynamic>.from(entry));
      if (wallets.any((w) => w.address == wallet.address)) continue;
      wallets.add(wallet);
      added++;
    }
    if (added > 0) {
      await _saveWallets();
      notifyListeners();
    }
    return added;
  }

  Future<void> updateWallet(String address, {String? name, int? color}) async {
    final index = wallets.indexWhere((w) => w.address == address);
    if (index == -1) return;

    final old = wallets[index];
    wallets[index] = Wallet(
      address: old.address,
      privateKeyBase64: old.privateKeyBase64,
      mnemonic: old.mnemonic,
      name: name ?? old.name,
      color: color ?? old.color,
      accountIndex: old.accountIndex,
      watchOnly: old.watchOnly,
    );

    if (currentWallet?.address == address) {
      currentWallet = wallets[index];
    }

    await _saveWallets();
    notifyListeners();
  }

  Future<void> deleteWallet(String address) async {
    wallets.removeWhere((w) => w.address == address);

    if (currentWallet?.address == address) {
      _refreshSerial++;
      if (wallets.isNotEmpty) {
        currentWallet = wallets.first;
        _clearWalletScopedState();
        _storage.write(
            key: 'last_selected_wallet', value: currentWallet!.address);
        refresh();
      } else {
        currentWallet = null;
        _clearWalletScopedState();
        _storage.delete(key: 'last_selected_wallet');
      }
    }

    await _saveWallets();
    notifyListeners();
  }

  /// IMPORT WALLET LOGIC (Returns wallet data for preview/confirm)
  Future<Map<String, String>?> processInput(String input) =>
      compute(_processInputWorker, input);

  Future<List<Wallet>> _repairWalletList(List<Wallet> input) async {
    final repaired = <Wallet>[];
    final seen = <String>{};
    for (final wallet in input) {
      try {
        final checked = await _validatedWallet(wallet);
        if (seen.add(checked.address)) repaired.add(checked);
      } catch (e) {
        debugPrint("Skipping invalid wallet entry: $e");
      }
    }
    return repaired;
  }

  Future<Wallet> _validatedWallet(Wallet wallet) async {
    final derivedAddress = await _deriveAddressFromPrivateKey(wallet);
    if (derivedAddress == wallet.address) return wallet;
    debugPrint(
        "Wallet address repaired: stored ${wallet.address}, key derives $derivedAddress");
    return Wallet(
      address: derivedAddress,
      privateKeyBase64: wallet.privateKeyBase64,
      mnemonic: wallet.mnemonic,
      name: wallet.name,
      color: wallet.color,
      accountIndex: wallet.accountIndex,
    );
  }

  Future<String> _deriveAddressFromPrivateKey(Wallet wallet) async {
    final privKeyBytes = base64Decode(wallet.privateKeyBase64);
    if (privKeyBytes.length != 32) {
      throw StateError('Invalid private key length');
    }
    final pubKey = await ed25519PublicKey(privKeyBytes);
    return octraAddressFromPubKey(pubKey);
  }

  Future<bool> _walletMatchesPrivateKey(Wallet wallet) async {
    try {
      return await _deriveAddressFromPrivateKey(wallet) == wallet.address;
    } catch (_) {
      return false;
    }
  }

  void _clearWalletScopedState() {
    publicBalance = 0.0;
    nonce = 0;
    encryptedBalance = 0.0;
    encryptedRaw = 0;
    pendingPrivateTransfers = [];
    history = [];
    historyWalletAddress = currentWallet?.address;
    tokens = [];
  }

  bool _isActiveWallet(Wallet wallet) {
    return currentWallet?.address == wallet.address;
  }

  /// REFRESH ALL DATA
  Future<void> refresh() async {
    if (currentWallet == null) return;
    // The encrypted-balance decode below must use the node's actual
    // profile; a stale network-name guess mis-decodes silently.
    await refreshPvacCapability();
    _syncPvacProfile();
    final wallet = currentWallet!; // Use local var for thread safetyish
    final refreshId = ++_refreshSerial;
    isLoading = true;
    historyWalletAddress = wallet.address;
    notifyListeners();

    try {
      if (nativeCore.isAvailable) {
        await nativeCore.health();
      }

      final results = await Future.wait([
        rpc.getBalanceAndNonce(wallet.address),
        rpc.getStaging(),
      ]);

      final bn = results[0];
      final staging = results[1];
      if (!_isActiveRefresh(refreshId, wallet)) return;

      publicBalance = bn['balance'];
      nonce = bn['nonce'];

      if (staging.containsKey('staged_transactions')) {
        final staged = staging['staged_transactions'] as List;
        final myStaged = staged.where((tx) => tx['from'] == wallet.address);
        if (myStaged.isNotEmpty) {
          final maxStaged = myStaged
              .map((tx) => int.parse(tx['nonce'].toString()))
              .reduce((curr, next) => curr > next ? curr : next);
          if (maxStaged > nonce) {
            nonce = maxStaged;
          }
        }
      }

      await _fetchEncryptedBalance(wallet);
      if (!_isActiveRefresh(refreshId, wallet)) return;
      await _fetchHistory(wallet, limit: 20, offset: 0);
    } catch (e) {
      debugPrint("Refresh error: $e");
    } finally {
      isLoading = false;
      notifyListeners();
      // Keep the PVAC key state fresh for the Home card / menu. The
      // probe self-gates (known state for this wallet + network, or a
      // probe already in flight), so calling it here is cheap.
      probePvacKeyState();
    }
  }

  bool _isActiveRefresh(int refreshId, Wallet wallet) {
    return refreshId == _refreshSerial && _isActiveWallet(wallet);
  }

  Future<void> _fetchHistory(Wallet wallet,
      {int limit = 20, int offset = 0}) async {
    try {
      final res = await rpc.getTransactionsByAddress(
        wallet.address,
        limit: limit,
        offset: offset,
      );
      final txList = res?['transactions'] ?? res?['recent_transactions'];
      if (currentWallet?.address != wallet.address) return;
      if (txList is List) {
        history = await Future.wait(
          txList.whereType<Map>().map((tx) => _normalizeHistoryTx(
              Map<String, dynamic>.from(tx), wallet.address)),
        );
        historyWalletAddress = wallet.address;
        if (offset == 0) await _detectIncomingActivity(wallet);
      } else {
        history = [];
        historyWalletAddress = wallet.address;
      }
    } catch (e) {
      if (currentWallet?.address == wallet.address) {
        history = [];
        historyWalletAddress = wallet.address;
      }
      debugPrint("History fetch error: $e");
    }
  }

  /// In-app activity alerts: when a refresh finds incoming
  /// transactions newer than the last one seen for this wallet +
  /// network, surface a banner (and a History tab badge) instead
  /// of staying silent. The first load only records the baseline.
  String? activityAlertText;
  int activityUnread = 0;

  Future<void> _detectIncomingActivity(Wallet wallet) async {
    try {
      final incoming =
          history.where((t) => t['direction'] == 'IN').toList();
      if (incoming.isEmpty) return;
      final newest = incoming.first;
      final hash = (newest['hash'] ?? '').toString();
      if (hash.isEmpty) return;
      final key =
          'last_incoming_${_networkProfileCache}_${wallet.address}';
      final seen = await _storage.read(key: key);
      if (seen == null) {
        await _storage.write(key: key, value: hash);
        return;
      }
      if (seen == hash) return;
      var count = 0;
      for (final t in incoming) {
        if (t['hash'] == seen) break;
        count++;
      }
      if (count == 0) return;
      activityUnread = count;
      final from = (newest['from'] ?? '').toString();
      final shortFrom = from.length > 14
          ? '${from.substring(0, 7)}…${from.substring(from.length - 5)}'
          : from;
      activityAlertText = count == 1
          ? 'New payment received: ${newest['amount_label']} from $shortFrom'
          : '$count new incoming transactions';
      await _storage.write(key: key, value: hash);
    } catch (_) {
      // Alerts are best-effort; history itself already loaded.
    }
  }

  void clearActivityAlert() {
    if (activityAlertText == null && activityUnread == 0) return;
    activityAlertText = null;
    activityUnread = 0;
    notifyListeners();
  }

  Future<Map<String, dynamic>> _normalizeHistoryTx(
    Map<String, dynamic> tx,
    String walletAddress,
  ) async {
    final normalized = Map<String, dynamic>.from(tx);
    final hash = (tx['hash'] ?? tx['tx_hash'] ?? '').toString();
    final from = (tx['from'] ?? '').toString();
    final to = (tx['to_'] ?? tx['to'] ?? '').toString();
    final opType = (tx['op_type'] ?? 'standard').toString();

    normalized['hash'] = hash;
    normalized['from'] = from;
    normalized['to'] = to;
    normalized['op_type'] = opType;

    var displayTo = to;
    var title = _titleForOp(opType, tx);
    var amountLabel = _formatOctAmount(tx['amount_raw'] ?? tx['amount']);
    var tokenSymbol = '';

    if (opType == 'call' && tx['encrypted_data']?.toString() == 'transfer') {
      final parsed = _parseTokenTransfer(tx);
      if (parsed != null) {
        displayTo = parsed['to'] ?? displayTo;
        final tokenMeta = await _loadTokenMeta(to);
        tokenSymbol = tokenMeta['symbol'] ?? '';
        final decimals = int.tryParse(tokenMeta['decimals'] ?? '0') ?? 0;
        amountLabel =
            _formatTokenAmount(parsed['amount'] ?? '0', decimals, tokenSymbol);
        title =
            tokenSymbol.isEmpty ? 'Token Transfer' : '$tokenSymbol Transfer';
      }
    } else if (opType == 'deploy') {
      final deployArgs = _parseJsonList(tx['message']);
      if (deployArgs != null && deployArgs.length >= 2) {
        tokenSymbol = deployArgs[1].toString();
        title = tokenSymbol.isEmpty ? 'Program Deploy' : 'Deploy $tokenSymbol';
      }
    } else if (opType == 'stealth' || opType == 'claim') {
      amountLabel = 'Private';
    }

    final isOut = from == walletAddress;
    final isIn = displayTo == walletAddress && !isOut;
    normalized['direction'] = isOut ? 'OUT' : (isIn ? 'IN' : 'SELF');
    normalized['display_to'] = displayTo;
    normalized['tx_title'] = title;
    normalized['amount_label'] = amountLabel;
    normalized['token_symbol'] = tokenSymbol;
    normalized['explorer_url'] =
        hash.isEmpty ? '' : '$explorerBaseUrlSync/tx.html?hash=$hash';
    normalized['amount'] =
        _octAmountValue(tx['amount_raw'] ?? tx['amount']).toString();
    return normalized;
  }

  String _titleForOp(String opType, Map<String, dynamic> tx) {
    if ((opType.isEmpty || opType == 'standard')) return 'OCT Transfer';
    if (opType == 'call') {
      final method = tx['encrypted_data']?.toString();
      if (method != null && method.isNotEmpty) return '$method()';
      return 'Program Call';
    }
    const labels = {
      'stealth': 'Stealth Transfer',
      'claim': 'Stealth Claim',
      'encrypt': 'Encrypt Balance',
      'decrypt': 'Decrypt Balance',
      'private': 'Private Transfer',
      'recrypt': 'Recrypt',
      'deploy': 'Program Deploy',
      'upgrade': 'Program Upgrade',
    };
    return labels[opType] ?? opType.replaceAll('_', ' ');
  }

  Map<String, String>? _parseTokenTransfer(Map<String, dynamic> tx) {
    final parsed = _parseJsonList(tx['message']);
    if (parsed == null || parsed.length < 2) return null;
    return {
      'to': parsed[0].toString(),
      'amount': parsed[1].toString(),
    };
  }

  List<dynamic>? _parseJsonList(dynamic value) {
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value.toString());
      return decoded is List ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _loadTokenMeta(String programAddress) async {
    if (programAddress.isEmpty) return const {};
    final cached = _tokenMetaCache[programAddress];
    if (cached != null) return cached;
    final symbol = await rpc.programStorageRpc(programAddress, 'symbol') ??
        await rpc.contractStorageRpc(programAddress, 'symbol');
    final decimals = await rpc.programStorageRpc(programAddress, 'decimals') ??
        await rpc.contractStorageRpc(programAddress, 'decimals');
    final meta = {
      if (symbol != null) 'symbol': symbol.toString(),
      if (decimals != null) 'decimals': decimals.toString(),
    };
    _tokenMetaCache[programAddress] = meta;
    return meta;
  }

  double _octAmountValue(dynamic rawValue) {
    final text = rawValue?.toString() ?? '0';
    final raw = double.tryParse(text) ?? 0.0;
    return raw / kMicro;
  }

  String _formatOctAmount(dynamic rawValue) {
    final value = _octAmountValue(rawValue);
    if (value == 0) return '0 OCT';
    if (value > 0 && value < 0.001) return '< 0.001 OCT';
    return '${value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '')} OCT';
  }

  String _formatTokenAmount(String raw, int decimals, String symbol) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) digits = '0';
    if (decimals > 0) {
      while (digits.length <= decimals) {
        digits = '0$digits';
      }
      final split = digits.length - decimals;
      final whole = digits.substring(0, split);
      final fraction = digits.substring(split).replaceFirst(RegExp(r'0+$'), '');
      digits = fraction.isEmpty ? whole : '$whole.$fraction';
    }
    return symbol.isEmpty ? digits : '$digits $symbol';
  }

  Future<Map<String, dynamic>> recommendedFee(
    String operationType, {
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now();
    final cacheFresh = _feeCacheAt != null &&
        now.difference(_feeCacheAt!) < const Duration(seconds: 30);
    if (!forceRefresh && cacheFresh && _feeCache.containsKey(operationType)) {
      return _feeCache[operationType]!;
    }

    try {
      final live = await rpc.getRecommendedFee(operationType);
      if (live != null && live.isNotEmpty) {
        final normalized = _normalizeFee(operationType, live);
        _feeCache[operationType] = normalized;
        _feeCacheAt = now;
        return normalized;
      }
    } catch (e) {
      debugPrint("Fee fetch error for $operationType: $e");
    }

    final fallback = _fallbackFee(operationType);
    _feeCache[operationType] = fallback;
    _feeCacheAt = now;
    return fallback;
  }

  // --- Circles (viewer, v1.4; signed + sealed reads v1.4.2) ---

  /// Builds the wallet-signed authorization for a circle read, the
  /// scheme behind the node's `...Auth` RPC variants (upstream
  /// tx_builder.hpp `sign_circle_read_request`): the message is the
  /// domain "octra_circle_auth_v2" followed by "|len:field" for
  /// [op, circle_id, address, subject], Ed25519-signed with the
  /// active wallet's key. Returns [address, pubkeyB64, sigB64] to
  /// append to the RPC params.
  Future<List<String>> _circleReadAuth(
      String op, String circleId, String subject) async {
    final wallet = currentWallet;
    if (wallet == null) throw StateError('No wallet loaded.');
    final frame = StringBuffer('octra_circle_auth_v2');
    for (final field in [op, circleId, wallet.address, subject]) {
      frame.write('|${utf8.encode(field).length}:$field');
    }
    return [
      wallet.address,
      await _walletPublicKeyBase64(wallet),
      await _signMessageBase64(wallet, frame.toString()),
    ];
  }

  /// Public metadata for a circle. Tries the unauthenticated
  /// `circle_info` read first (as the official web client does) and
  /// falls back to the wallet-signed `octra_circleInfoAuth` when the
  /// node refuses the public read. Throws a StateError carrying a
  /// plain-language message for the UI to present.
  Future<Map<String, dynamic>> fetchCircleInfo(String circleId) async {
    final res = await rpc.rpcCall('circle_info', [circleId]);
    final err = rpc.rpcError(res);
    if (err == null) {
      final result = rpc.rpcResult(res);
      if (result is Map) return Map<String, dynamic>.from(result);
      throw StateError(
          'The node returned an unexpected response. Try again later.');
    }
    if (err.contains('not found') || currentWallet == null) {
      throw StateError(err);
    }
    try {
      final auth = await _circleReadAuth('octra_circle_info', circleId, '');
      final authRes = await rpc
          .rpcCall('octra_circleInfoAuth', [circleId, ...auth]);
      final authErr = rpc.rpcError(authRes);
      if (authErr != null) throw StateError(authErr);
      final result = rpc.rpcResult(authRes);
      if (result is Map) return Map<String, dynamic>.from(result);
      throw StateError(
          'The node returned an unexpected response. Try again later.');
    } catch (_) {
      throw StateError(err);
    }
  }

  /// One read-only circle-runtime bridge read (see
  /// circle_bridge_policy.dart for the spec table). The public RPC
  /// is tried first; on refusal, and only when a signing wallet is
  /// loaded, the wallet-signed Auth variant is used with upstream's
  /// exact op/subject framing. The caller (circle browser) must
  /// already have obtained the user's per-circle read grant.
  /// Returns the node result verbatim as a JSON object; scalar/list
  /// results are wrapped so the bridge always replies with a map.
  Future<Map<String, dynamic>> fetchCircleBridgeRead(
      String circleId, CircleBridgeReadSpec spec,
      Map<String, dynamic> payload) async {
    spec.validate(payload);
    final params = spec.params(circleId, payload);
    var res = await rpc.rpcCall(spec.publicRpc, params);
    var err = rpc.rpcError(res);
    final wallet = currentWallet;
    if (err != null && wallet != null && !wallet.watchOnly) {
      final auth =
          await _circleReadAuth(spec.authOp, circleId, spec.subject(payload));
      final authRes =
          await rpc.rpcCall(spec.authRpc, [...params, ...auth]);
      if (rpc.rpcError(authRes) == null) {
        res = authRes;
        err = null;
      }
    }
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  /// Submits one prepared low-level runtime bridge write (see
  /// prepareBridgeRuntimeWrite in circle_bridge_policy.dart):
  /// a zero-amount signed transaction to the opened circle with
  /// the prepared op_type, encrypted_data and JSON message /
  /// params, at the exact fee the user confirmed. Relay
  /// claim/cancel first embed the wallet's signature over the
  /// prepared subject (upstream ed25519_sign_detached, base64).
  /// The caller (circle browser) must already have obtained the
  /// per-call native confirmation for this exact prepared value
  /// and re-checked the signing wallet; watch-only is refused
  /// here again so no other caller can bypass it.
  Future<RpcResponse> submitCircleRuntimeWrite(
      BridgeRuntimeWrite write) async {
    final wallet = currentWallet;
    if (wallet == null || wallet.watchOnly) {
      throw StateError('No signing wallet loaded.');
    }
    final messageFields = write.messageFields == null
        ? null
        : Map<String, dynamic>.from(write.messageFields!);
    if (write.relaySubject != null) {
      // The subject embeds the signing address as relay_id; if
      // the wallet changed since preparation, signing it would
      // attest a claim for a wallet the user never confirmed.
      if (messageFields?['relay_id'] != wallet.address) {
        throw StateError('wallet session changed');
      }
      messageFields!['signature'] =
          await _signMessageBase64(wallet, write.relaySubject!);
    }
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": write.circleId,
      "amount": "0",
      "nonce": txNonce,
      "ou": write.feeOu.toString(),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": write.opType,
      if (write.encryptedData != null) "encrypted_data": write.encryptedData,
      "message": write.params != null
          ? jsonEncode(write.params)
          : jsonEncode(messageFields),
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  /// Public keys for the `wallet.keys` bridge read: address,
  /// Ed25519 public key and stealth view public key. The native
  /// derive op also returns the view *private* key; it is dropped
  /// here and never crosses to the circle page.
  Future<Map<String, dynamic>> fetchBridgeWalletKeys() async {
    final wallet = currentWallet;
    if (wallet == null || wallet.watchOnly) {
      throw StateError('No signing wallet loaded.');
    }
    final derived = await pvacWorker.deriveViewKeypair(
        privateKeyBase64: wallet.privateKeyBase64);
    final viewPub = derived['view_public_key_b64']?.toString() ?? '';
    if (viewPub.isEmpty) {
      throw StateError('View public key unavailable.');
    }
    return {
      'address': wallet.address,
      'public_key': await _walletPublicKeyBase64(wallet),
      'view_pubkey': viewPub,
    };
  }

  /// Program info for a circle; null when the node does not serve it.
  Future<Map<String, dynamic>?> fetchCircleProgramInfo(
      String circleId) async {
    try {
      final res = await rpc.rpcCall('octra_circleProgramInfo', [circleId]);
      if (rpc.rpcError(res) != null) return null;
      final result = rpc.rpcResult(res);
      return result is Map ? Map<String, dynamic>.from(result) : null;
    } catch (_) {
      return null;
    }
  }

  /// Object refs of a circle. The public list read is tried first;
  /// when the node requires an authenticated read, the wallet-signed
  /// `octra_circleObjectListAuth` variant is used (the only form the
  /// official client attempts). A refusal from both is returned in
  /// [error].
  Future<(List<String> refs, String? error)> fetchCircleObjectRefs(
      String circleId) async {
    var res = await rpc.rpcCall('octra_circleObjectList', [circleId]);
    var err = rpc.rpcError(res);
    if (err != null && currentWallet != null) {
      try {
        final auth =
            await _circleReadAuth('octra_circle_object_list', circleId, '');
        final authRes = await rpc
            .rpcCall('octra_circleObjectListAuth', [circleId, ...auth]);
        if (rpc.rpcError(authRes) == null) {
          res = authRes;
          err = null;
        }
      } catch (_) {
        // Keep the public read's error.
      }
    }
    if (err != null) return (<String>[], err);
    final result = rpc.rpcResult(res);
    final refs = <String>[];
    void collect(dynamic node) {
      if (node is List) {
        for (final entry in node) {
          collect(entry);
        }
      } else if (node is Map) {
        final ref = node['ref'] ?? node['object_ref'] ?? node['id'];
        if (ref != null) {
          refs.add(ref.toString());
        } else {
          for (final v in node.values) {
            collect(v);
          }
        }
      } else if (node is String && node.isNotEmpty) {
        refs.add(node);
      }
    }

    collect(result);
    return (refs, null);
  }

  /// Opens one resource of a circle at [path] (default /index.html),
  /// mirroring the official client's simple viewing mode. Public
  /// circles serve the asset body directly (`circle_asset`). Sealed
  /// circles (`sealedMode`, from the circle's resource_mode) serve
  /// only ciphertext: it is fetched by resource key — the public
  /// read first, then the wallet-signed
  /// `octra_circleAssetCiphertextByResourceKeyAuth` — and decrypted
  /// locally with [passphrase], which never leaves the device.
  /// Throws a StateError/FormatException with a plain-language
  /// message on failure.
  Future<({Uint8List bytes, String contentType, bool sealed})>
      openCircleResource(
    String circleId, {
    String path = '/index.html',
    required bool sealedMode,
    String passphrase = '',
  }) async {
    final normalized = normalizeCircleResourcePath(path);
    if (!sealedMode) {
      final res = await rpc.rpcCall('circle_asset', [circleId, normalized]);
      final err = rpc.rpcError(res);
      if (err != null) throw StateError(err);
      final result = rpc.rpcResult(res);
      if (result is! Map) {
        throw StateError(
            'The node returned an unexpected response. Try again later.');
      }
      final map = Map<String, dynamic>.from(result);
      final bodyB64 = map['body_b64']?.toString() ?? '';
      return (
        bytes: Uint8List.fromList(base64Decode(bodyB64)),
        contentType: (map['content_type'] ?? '').toString(),
        sealed: false,
      );
    }
    if (passphrase.isEmpty) {
      throw StateError('This circle\'s resources are sealed — enter '
          'the sealed read passphrase to open them.');
    }
    final resourceKey = circleResourceKey(circleId, normalized);
    var res = await rpc.rpcCall(
        'circle_asset_ciphertext_by_resource_key', [circleId, resourceKey]);
    if (rpc.rpcError(res) != null && currentWallet != null) {
      final auth = await _circleReadAuth(
          'octra_circle_asset_ciphertext_by_resource_key',
          circleId,
          'resource_key|$resourceKey');
      res = await rpc.rpcCall('octra_circleAssetCiphertextByResourceKeyAuth',
          [circleId, resourceKey, ...auth]);
    }
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is! Map) {
      throw StateError(
          'The node returned an unexpected response. Try again later.');
    }
    final asset = Map<String, dynamic>.from(result);
    final bytes = await decryptSealedAsset(
      circleId: circleId,
      asset: asset,
      passphrase: passphrase,
    );
    return (
      bytes: bytes,
      contentType: (asset['content_type'] ?? '').toString(),
      sealed: true,
    );
  }

  String get _recentCirclesKey => 'recent_circles_$networkProfileSync';

  Future<List<String>> loadRecentCircles() async {
    try {
      final raw = await _storage.read(key: _recentCirclesKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> rememberRecentCircle(String circleId) async {
    final current = await loadRecentCircles();
    final next = <String>[
      circleId,
      ...current.where((id) => id != circleId),
    ].take(8).toList();
    await _storage.write(key: _recentCirclesKey, value: jsonEncode(next));
  }

  Future<void> removeRecentCircle(String circleId) async {
    final current = await loadRecentCircles();
    final next = current.where((id) => id != circleId).toList();
    await _storage.write(key: _recentCirclesKey, value: jsonEncode(next));
  }

  Future<String> recommendedFeeRaw(String operationType) async {
    final fee = await recommendedFee(operationType);
    return (fee['recommended'] ?? fee['minimum'] ?? '1000').toString();
  }

  Map<String, dynamic> _normalizeFee(
    String operationType,
    Map<String, dynamic> fee,
  ) {
    final fallback = _fallbackFee(operationType);
    String value(String key) {
      final raw = fee[key] ?? fallback[key] ?? '1000';
      final parsed = int.tryParse(raw.toString());
      if (parsed == null || parsed <= 0) return fallback[key].toString();
      return parsed.toString();
    }

    return {
      ...fee,
      'minimum': value('minimum'),
      'base_fee': value('base_fee'),
      'recommended': value('recommended'),
      'fast': value('fast'),
      'source': 'octra_recommendedFee',
    };
  }

  Map<String, dynamic> _fallbackFee(String operationType) {
    const table = {
      'standard': {
        'minimum': '1000',
        'base_fee': '1000',
        'recommended': '10000',
        'fast': '30000',
      },
      'call': {
        'minimum': '1000',
        'base_fee': '1000',
        'recommended': '1000',
        'fast': '2000',
      },
      'deploy': {
        'minimum': '200000',
        'base_fee': '200000',
        'recommended': '200000',
        'fast': '400000',
      },
      // PVAC fees collapsed with the v3 node (live encrypt/key_switch
      // recommended ≈ 3,375 ou on mainnet, 2026-12-16). These are
      // offline fallbacks only — the node's octra_recommendedFee
      // answer always wins — so they stay modest: a too-low fallback
      // is rejected by the node, a too-high one would overcharge.
      'encrypt': {
        'minimum': '3000',
        'base_fee': '3000',
        'recommended': '10000',
        'fast': '20000',
      },
      'decrypt': {
        'minimum': '3000',
        'base_fee': '3000',
        'recommended': '10000',
        'fast': '20000',
      },
      'key_switch': {
        'minimum': '3000',
        'base_fee': '3000',
        'recommended': '10000',
        'fast': '20000',
      },
      'stealth': {
        'minimum': '3000',
        'base_fee': '3000',
        'recommended': '10000',
        'fast': '20000',
      },
      'claim': {
        'minimum': '3000',
        'base_fee': '3000',
        'recommended': '3000',
        'fast': '6000',
      },
    };
    return Map<String, dynamic>.from(
      table[operationType] ?? table['standard']!,
    );
  }

  String formatFeeRaw(String raw) {
    final value = (int.tryParse(raw) ?? 0) / kMicro;
    if (value == 0) return '0 OCT';
    if (value > 0 && value < 0.001) return '< 0.001 OCT';
    return '${value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '')} OCT';
  }

  Future<Map<String, dynamic>?> getTransactionFullDetails(String hash) async {
    final res = await rpc.getTx(hash);
    final body = rpc.rpcResult(res);
    if (body is Map<String, dynamic>) {
      return body;
    }
    if (body is Map) {
      return Map<String, dynamic>.from(body);
    }
    if (res.statusCode == 200 && res.json is Map) {
      return Map<String, dynamic>.from(res.json as Map);
    }
    return null;
  }

  Future<T> _runPvacTask<T>(
    String status,
    Future<T> Function() task, {
    bool showProgress = true,
    Duration? timeout,
    String? hint,
  }) async {
    if (showProgress) {
      _pvacBusyCount++;
      isPvacBusy = true;
      pvacStatus = status;
      pvacStatusHint = hint;
      notifyListeners();
    }
    try {
      final future = task();
      if (timeout == null) return await future;
      // The timeout releases the UI when it fires. Native proof work
      // cannot be cancelled mid-flight, so it drains in the background;
      // its late result or error is swallowed here instead of surfacing
      // as an unhandled async error behind a stuck overlay.
      future.then((_) {}, onError: (_) {});
      return await future.timeout(
        timeout,
        onTimeout: () => throw TimeoutException(
          '$status timed out after ${timeout.inSeconds} seconds',
        ),
      );
    } finally {
      if (showProgress) {
        _pvacBusyCount--;
        if (_pvacBusyCount <= 0) {
          _pvacBusyCount = 0;
          isPvacBusy = false;
          pvacStatus = null;
          pvacStatusHint = null;
        }
        notifyListeners();
      }
    }
  }

  Future<T> _runTimedStage<T>(
    String stage,
    Future<T> Function() task, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final result = await task().timeout(
        timeout,
        onTimeout: () {
          throw TimeoutException(
            '$stage timed out after ${timeout.inSeconds} seconds',
          );
        },
      );
      debugPrint('$stage completed in ${sw.elapsedMilliseconds} ms');
      return result;
    } catch (e) {
      debugPrint('$stage failed after ${sw.elapsedMilliseconds} ms: $e');
      rethrow;
    }
  }

  /// SEND TRANSACTION
  Future<RpcResponse> sendTransaction(
      String to, double amount, String? msg) async {
    if (currentWallet == null) return RpcResponse(0, "", null);
    final feeRaw = await recommendedFeeRaw('standard');
    return _sendStandardExact(
      to: to,
      amountRawOu: BigInt.from((amount * 1000000).toInt()),
      feeOu: int.tryParse(feeRaw) ?? 1000,
      msg: msg,
    );
  }

  /// Exact-amount standard transfer for the circle bridge
  /// `wallet.send`: amount and fee are the exact integers the
  /// user confirmed in the native dialog — no double ever
  /// touches them, so the signed values cannot drift from the
  /// shown values by rounding.
  Future<RpcResponse> sendTransactionExact({
    required String to,
    required BigInt amountRawOu,
    required int feeOu,
  }) {
    final wallet = currentWallet;
    if (wallet == null || wallet.watchOnly) {
      throw StateError('No signing wallet loaded.');
    }
    return _sendStandardExact(
      to: to,
      amountRawOu: amountRawOu,
      feeOu: feeOu,
      msg: null,
    );
  }

  Future<RpcResponse> _sendStandardExact({
    required String to,
    required BigInt amountRawOu,
    required int feeOu,
    required String? msg,
  }) async {
    if (currentWallet == null) return RpcResponse(0, "", null);
    final wallet = currentWallet!;

    // Refresh nonce first
    await refresh(); // or just get staging

    // Get staging nonce
    final staging = await rpc.getStaging();
    int currentNonce = nonce;
    if (staging.containsKey('staged_transactions')) {
      final staged = staging['staged_transactions'] as List;
      final myStaged = staged.where((tx) => tx['from'] == wallet.address);
      if (myStaged.isNotEmpty) {
        final maxStagedNonce = myStaged
            .map((tx) => int.parse(tx['nonce'].toString()))
            .reduce((cur, next) => cur > next ? cur : next);
        if (maxStagedNonce >= currentNonce) {
          currentNonce = maxStagedNonce;
        }
      }
    }

    if (!await _walletMatchesPrivateKey(wallet)) {
      return RpcResponse(
          0, "Selected wallet address does not match its private key", null);
    }

    final txNonce = currentNonce + 1;
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": to, // Note: cli.py uses 'to_' (line 502)
      "amount": amountRawOu.toString(),
      "nonce": txNonce,
      "ou": feeOu.toString(),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "standard",
    };

    if (msg != null && msg.isNotEmpty) {
      payload["message"] = msg;
    }

    final signed = await _signTxPayload(wallet, payload);

    return await rpc.sendTransaction(signed);
  }

  Future<List<RpcResponse>> sendBulkPublicTransfers(
    List<Map<String, String>> recipients,
  ) async {
    if (currentWallet == null) return [RpcResponse(0, "No wallet", null)];
    final wallet = currentWallet!;
    final filtered = recipients.where((item) {
      final to = item['to']?.trim() ?? '';
      final amount = double.tryParse(item['amount']?.trim() ?? '');
      return to.isNotEmpty && amount != null && amount > 0;
    }).toList();

    if (filtered.isEmpty) return [RpcResponse(0, "No valid recipients", null)];
    if (filtered.length > 5) {
      return [RpcResponse(0, "Bulk send supports up to 5 recipients", null)];
    }

    await refresh();
    final startNonce = await _nextNonce(wallet);
    final feeRaw = await recommendedFeeRaw('standard');
    final responses = <RpcResponse>[];

    for (var i = 0; i < filtered.length; i++) {
      final item = filtered[i];
      final amount = double.parse(item['amount']!.trim());
      final amountRaw = (amount * 1000000).toInt();
      final message = item['message']?.trim() ?? '';
      final payload = <String, dynamic>{
        "from": wallet.address,
        "to_": item['to']!.trim(),
        "amount": amountRaw.toString(),
        "nonce": startNonce + i,
        "ou": feeRaw,
        "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
        "op_type": "standard",
      };
      if (message.isNotEmpty) {
        payload["message"] = message;
      }

      final signed = await _signTxPayload(wallet, payload);
      final res = await rpc.sendTransaction(signed);
      responses.add(res);
      if (rpc.rpcError(res) != null) break;
    }

    await refresh();
    return responses;
  }

  Future<List<Map<String, dynamic>>> loadTokens() async {
    final wallet = currentWallet;
    if (wallet == null) return const [];

    final custom = await _customTokenAddresses(wallet);
    final loaded = <Map<String, dynamic>>[];
    final foundAddresses = <String>{};

    try {
      final tokenList = await rpc.tokensByAddressRpc(wallet.address);
      for (final item in tokenList) {
        if (item is! Map) continue;
        final address = item['address']?.toString() ?? '';
        if (address.isEmpty) continue;
        foundAddresses.add(address);
        final symbol = item['symbol']?.toString() ?? '';
        loaded.add({
          'address': address,
          'symbol': symbol.length > 10 ? symbol.substring(0, 10) : symbol,
          'name': (item['name']?.toString().isNotEmpty ?? false)
              ? item['name'].toString()
              : symbol,
          'decimals': item['decimals']?.toString() ?? '0',
          'total_supply': item['total_supply']?.toString() ?? '0',
          'balance': item['balance']?.toString() ?? '0',
        });
      }
    } catch (e) {
      debugPrint("Token list error: $e");
    }

    // Load custom-pinned tokens not returned by octra_tokensByAddress (zero balance)
    for (final address in custom) {
      if (foundAddresses.contains(address) || address.isEmpty) continue;
      final token = await _loadToken(address, wallet.address);
      if (token != null) loaded.add(token);
    }

    tokens = loaded;
    notifyListeners();
    return loaded;
  }

  Future<Map<String, dynamic>?> importCustomToken(
      String contractAddress) async {
    final wallet = currentWallet;
    final address = contractAddress.trim();
    if (wallet == null || address.isEmpty) return null;

    final token = await _loadToken(address, wallet.address);
    if (token == null) return null;

    final custom = await _customTokenAddresses(wallet);
    if (!custom.contains(address)) {
      custom.add(address);
      await _storage.write(
        key: 'custom_tokens_${wallet.address}',
        value: jsonEncode(custom),
      );
    }

    await loadTokens();
    return token;
  }

  Future<void> removeCustomToken(String contractAddress) async {
    final wallet = currentWallet;
    if (wallet == null) return;
    final custom = await _customTokenAddresses(wallet);
    custom.remove(contractAddress);
    await _storage.write(
      key: 'custom_tokens_${wallet.address}',
      value: jsonEncode(custom),
    );
    await loadTokens();
  }

  Future<RpcResponse> transferToken(
    Map<String, dynamic> token,
    String to,
    String humanAmount,
  ) async {
    final wallet = currentWallet;
    if (wallet == null) return RpcResponse(0, "No wallet", null);

    final tokenAddress = token['address']?.toString() ?? '';
    final decimals = int.tryParse(token['decimals']?.toString() ?? '0') ?? 0;
    final rawAmount = _parseUnits(humanAmount, decimals);
    final rawAmountInt = rawAmount == null ? null : int.tryParse(rawAmount);
    if (tokenAddress.isEmpty ||
        to.trim().isEmpty ||
        rawAmountInt == null ||
        rawAmountInt <= 0) {
      return RpcResponse(0, "Invalid token transfer", null);
    }

    final txNonce = await _nextNonce(wallet);
    final feeRaw = await recommendedFeeRaw('call');
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": tokenAddress,
      "amount": "0",
      "nonce": txNonce,
      "ou": feeRaw,
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "call",
      "encrypted_data": "transfer",
      "message": jsonEncode([to.trim(), rawAmountInt]),
    };
    final signed = await _signTxPayload(wallet, payload);
    final res = await rpc.sendTransaction(signed);
    await loadTokens();
    return res;
  }

  /// Generic signed contract call, same wire format as [transferToken]:
  /// op_type "call", the method name in encrypted_data and JSON params in
  /// message. [amountRaw] is the OCT value attached to the call, in ou.
  Future<RpcResponse> callContract({
    required String address,
    required String method,
    required List<dynamic> params,
    String amountRaw = '0',
    String? feeOu,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) return RpcResponse(0, "No wallet", null);
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": address,
      "amount": amountRaw,
      "nonce": txNonce,
      "ou": feeOu ?? await recommendedFeeRaw('call'),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "call",
      "encrypted_data": method,
      "message": jsonEncode(params),
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  /// Circle program read (mirrors webcli `octra_circleView`): runs a
  /// view method against a circle's program without a transaction.
  /// Falls back to the wallet-signed `octra_circleViewAuth` when the
  /// node requires an authenticated read.
  Future<Map<String, dynamic>> viewCircleProgram(
    String circleId,
    String method,
    String paramsJson, {
    bool includeStorage = false,
  }) async {
    final caller = currentWallet?.address ?? '';
    var res = await rpc.rpcCall('octra_circleView',
        [circleId, method, paramsJson, caller, includeStorage]);
    if (rpc.rpcError(res) != null && currentWallet != null) {
      final digest =
          crypto_hash.sha256.convert(utf8.encode(paramsJson)).toString();
      final auth = await _circleReadAuth('octra_circle_view', circleId,
          '$method|$digest|${includeStorage ? '1' : '0'}');
      res = await rpc.rpcCall('octra_circleViewAuth',
          [circleId, method, paramsJson, ...auth, includeStorage]);
    }
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  /// Circle program call (mirrors webcli POST /api/program/call with
  /// a circle_id): a signed `circle_call` transaction — the method
  /// name rides in encrypted_data and the JSON params in message,
  /// exactly like [callContract] but with the circle op type and
  /// webcli's default fee of 1000 ou when none is specified.
  Future<RpcResponse> callCircleProgram({
    required String circleId,
    required String method,
    required List<dynamic> params,
    String? paramsRaw,
    String amountRaw = '0',
    String? feeOu,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) return RpcResponse(0, "No wallet", null);
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": circleId,
      "amount": amountRaw,
      "nonce": txNonce,
      "ou": feeOu ?? '1000',
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "circle_call",
      "encrypted_data": method,
      "message": paramsRaw ?? jsonEncode(params),
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  // --- Programs (standalone contracts) + dev tools -----------------
  //
  // The node's own AML compiler and program RPCs — the same ones
  // webcli's IDE is built on — so OctraStudio can offer a real
  // programs IDE without bundling a compiler.

  /// Compiles AML source through the node (octra_compileAml).
  /// Returns the raw result map (bytecode, size, instructions,
  /// abi, deploy_payload, verification when present).
  Future<Map<String, dynamic>> compileAml(String source,
      {bool program = true}) async {
    final res = await rpc.rpcCall('octra_compileAml', [source, program]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    throw StateError('Unexpected compile response');
  }

  /// Multi-file AML compile (octra_compileAmlMulti): [files] maps
  /// project paths to their source; [mainPath] is the entry file.
  Future<Map<String, dynamic>> compileAmlMulti(
      Map<String, String> files, String mainPath,
      {bool program = true}) async {
    final res = await rpc.rpcCall('octra_compileAmlMulti', [
      {'files': files, 'main': mainPath, 'program': program}
    ]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    throw StateError('Unexpected compile response');
  }

  /// Standalone program info (vm_contract).
  Future<Map<String, dynamic>> programInfo(String address) async {
    final res = await rpc.rpcCall('vm_contract', [address]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  /// Read-only standalone program view (contract_call; params are
  /// embedded as raw JSON, exactly like webcli's program_view_raw).
  Future<Map<String, dynamic>> viewProgram(
      String address, String method, dynamic params) async {
    final caller = currentWallet?.address ?? '';
    final res =
        await rpc.rpcCall('contract_call', [address, method, params, caller]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  /// Standalone program call: a signed `program_exec` transaction
  /// (webcli /api/program/call without a circle id).
  Future<RpcResponse> callProgram({
    required String address,
    required String method,
    required List<dynamic> params,
    String? paramsRaw,
    String amountRaw = '0',
    String? feeOu,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) return RpcResponse(0, "No wallet", null);
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": address,
      "amount": amountRaw,
      "nonce": txNonce,
      "ou": feeOu ?? '1000',
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "program_exec",
      "encrypted_data": method,
      "message": paramsRaw ?? jsonEncode(params),
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  /// webcli's program deploy base fee: 200000 ou + 1000 ou per
  /// started KiB of deploy payload.
  ///
  /// Rust core slice 5: Rust primary, Dart fallback, identical
  /// arithmetic (differential-tested).
  static int programDeployBaseOu(int payloadSize,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest) {
      final native = OctraRustCore.tryLoad();
      if (native != null) return native.programDeployBaseOu(payloadSize);
      logRustCoreFallbackOnce('program deploy fee');
    }
    return 200000 + ((payloadSize + 1023) ~/ 1024) * 1000;
  }

  /// Deploys a compiled program (webcli /api/contract/deploy): the
  /// contract address is computed by the node from bytecode +
  /// deployer + deploy nonce; the deploy payload (when the
  /// compiler produced one) rides in encrypted_data under op
  /// `program_deploy`, with the fee webcli requires — the base
  /// formula, or the node's minimum when it is one of the
  /// sanctioned multiples (1x/2x/5x the base).
  Future<Map<String, dynamic>> deployProgram({
    required String bytecodeB64,
    String? deployPayload,
    String? params,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) throw StateError('No wallet selected');
    final txNonce = await _nextNonce(wallet);
    final addrRes = await rpc.rpcCall('octra_computeContractAddress',
        [bytecodeB64, wallet.address, txNonce]);
    final addrErr = rpc.rpcError(addrRes);
    if (addrErr != null) throw StateError(addrErr);
    final addrResult = rpc.rpcResult(addrRes);
    final contractAddress = addrResult is Map
        ? addrResult['address']?.toString() ?? ''
        : '';
    if (contractAddress.isEmpty) {
      throw StateError('The node did not return a contract address');
    }
    var feeOu = 200000;
    if (deployPayload != null && deployPayload.isNotEmpty) {
      final base = programDeployBaseOu(deployPayload.length);
      feeOu = base;
      final feeRes = await rpc.rpcCall('octra_recommendedFee', [
        'program_deploy',
        {'encrypted_data_len': deployPayload.length}
      ]);
      final feeResult = rpc.rpcResult(feeRes);
      if (feeResult is Map) {
        final parsed =
            int.tryParse((feeResult['minimum'] ?? '').toString());
        if (parsed != null &&
            (parsed == base || parsed == base * 2 || parsed == base * 5)) {
          feeOu = parsed;
        }
      }
    }
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": contractAddress,
      "amount": "0",
      "nonce": txNonce,
      "ou": feeOu.toString(),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": (deployPayload != null && deployPayload.isNotEmpty)
          ? "program_deploy"
          : "deploy",
      "encrypted_data": (deployPayload != null && deployPayload.isNotEmpty)
          ? deployPayload
          : bytecodeB64,
      if (params != null && params.isNotEmpty) "message": params,
    };
    final signed = await _signTxPayload(wallet, payload);
    final res = await rpc.sendTransaction(signed);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    return {'address': contractAddress, 'fee_ou': feeOu.toString()};
  }

  /// Transaction inspector data: the confirmed transaction when
  /// the node has it.
  Future<Map<String, dynamic>> inspectTransaction(String hash) async {
    final res = await rpc.rpcCall('octra_transaction', [hash]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  /// Raw PVAC migration status for any address (the same call the
  /// key_switch registration flow decides from).
  Future<Map<String, dynamic>> pvacMigrationStatus(String address) async {
    final res = await rpc.rpcCall('octra_pvacMigrationStatus', [address]);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    throw StateError('Unexpected migration status response');
  }

  /// Node status from the currently configured endpoint.
  Future<Map<String, dynamic>> nodeStatus() async {
    final res = await rpc.rpcCall('node_status', []);
    final err = rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = rpc.rpcResult(res);
    if (result is Map) return Map<String, dynamic>.from(result);
    return {'result': result};
  }

  // --- Circle Studio: create + publish circles ---------------------
  //
  // Mirrors webcli's circle deploy and asset-put flows exactly:
  // creating a circle is a `deploy_circle` transaction whose
  // descriptor JSON also determines the circle id (derived locally
  // from owner + deploy nonce + descriptor hash, so the id is
  // known before the transaction lands). Assets are
  // `circle_asset_put` transactions (body base64 in encrypted_data),
  // or `circle_asset_put_encrypted` for sealed circles, where the
  // body is an OCRS1 envelope produced on-device. Fees follow
  // webcli's size table; deploy costs a flat 200000 ou (0.2 OCT).

  static const int circleDeployFeeOu = 200000;
  static const int circleAssetDirectMaxBytes = 2097152;
  static const int circleAssetMaxBytes = 33554432;

  /// Chunk size for split uploads: 64 KiB under the 2 MiB fee
  /// boundary, so a full chunk prices at the 160000 ou tier instead
  /// of tipping into the 320000 ou tier the deployed node charges
  /// for a put of exactly 2 MiB (see circleAssetFeeOu). Chunk
  /// boundaries are the uploader's choice — the manifest records
  /// each chunk's path/size/sha256 and readers (our _reassemble in
  /// circle_server.dart, webcli) concatenate in manifest order.
  static const int circleAssetChunkBytes = 2097152 - 65536;

  /// webcli's circle_asset_ou_from_b64_len, expressed on raw size,
  /// with ONE correction against the deployed node (wave-6 live
  /// evidence, 2026-12-09): a put of exactly 2 MiB is rejected at
  /// the webcli price with code 113 "fee too low (min: 320000)" —
  /// the node's 160000 ou tier is strict (< 2 MiB), so the 2 MiB
  /// boundary below is `<`, not webcli's `<=`. The other tier
  /// boundaries keep webcli's `<=`: every recorded live put sat
  /// strictly inside its tier, so no evidence contradicts them.
  static int circleAssetFeeOu(int rawBytes,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest) {
      final native = OctraRustCore.tryLoad();
      if (native != null) return native.circleAssetFeeOu(rawBytes);
      logRustCoreFallbackOnce('circle asset fee');
    }
    if (rawBytes <= 4096) return 5000;
    if (rawBytes <= 16384) return 10000;
    if (rawBytes <= 32768) return 20000;
    if (rawBytes <= 131072) return 40000;
    if (rawBytes <= 524288) return 80000;
    if (rawBytes < 2097152) return 160000;
    if (rawBytes <= 8388608) return 320000;
    return 640000;
  }

  /// The deploy descriptor JSON, byte-identical to webcli's
  /// deployPayload + deploy_body assembly (key order matters: the
  /// descriptor is hashed into the circle id).
  ///
  /// Rust core slice 5: Rust primary, Dart fallback, byte-identical
  /// output (differential-tested; the on-chain deriveCircleId
  /// cross-check in slice 2 pins the public body).
  static String circleDeployBody(
      {required bool sealed, bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final body = native.circleDeployBody(sealed);
        if (body != null) return body;
      } else {
        logRustCoreFallbackOnce('circle deploy body');
      }
    }
    return _circleDeployBodyDart(sealed: sealed);
  }

  /// Dart implementation of [circleDeployBody] — the fallback when
  /// the Rust core cannot load.
  static String _circleDeployBodyDart({required bool sealed}) =>
      jsonEncode(<String, dynamic>{
        'runtime': 'octb',
        'privacy_class': sealed ? 'sealed' : 'public',
        'browser_mode': 'native_sealed',
        'resource_mode': sealed ? 'sealed_read' : 'public_resources',
        'code_b64': null,
        'policy_hash': null,
        'members_root': null,
        'export_policy': null,
        'limits': <String, dynamic>{
          'max_stable_bytes': '33554432',
          'max_assets_bytes': '33554432',
          'max_inline_value': '65536',
          'max_wasm_bytes': '33554432',
        },
      });

  /// sha256(tag || 0x00 || u32be(len) || part || ...) — the framing
  /// webcli uses for circle hashes (same as the resource key).
  static Uint8List _framedHash(String tag, List<List<int>> parts) {
    final builder = BytesBuilder(copy: false)
      ..add(utf8.encode(tag))
      ..addByte(0);
    for (final part in parts) {
      builder
        ..add((ByteData(4)..setUint32(0, part.length)).buffer.asUint8List())
        ..add(part);
    }
    return Uint8List.fromList(crypto_hash.sha256.convert(builder.toBytes()).bytes);
  }

  /// Derives the circle id a deploy will create, exactly as webcli:
  /// seed = H("octra:circle_deploy_id:v1", [owner, nonce_be8,
  /// H_hex("octra:circle_deploy_payload:v1", [deploy_body])]),
  /// id = "oct" + first 44 base58 chars of the seed.
  ///
  /// Rust core slice 2: the Rust core is primary when it loads.
  /// Its derivation was cross-checked against a real on-chain
  /// deploy (source circle octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsE
  /// G76uPQLJ from owner + nonce 4 + descriptor body — see
  /// test/rust_core_slice2_test.dart) and differential-tested
  /// against the Dart implementation below, which remains the
  /// fallback. Inputs containing NUL (which would truncate at the
  /// C ABI) always take the Dart path.
  static String deriveCircleId(
      String ownerAddress, int deployNonce, String deployBody,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest &&
        !ownerAddress.contains('\x00') &&
        !deployBody.contains('\x00')) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final id = native.deriveCircleId(ownerAddress, deployNonce, deployBody);
        if (id != null) return id;
      } else {
        logRustCoreFallbackOnce('circle id derivation');
      }
    }
    return _deriveCircleIdDart(ownerAddress, deployNonce, deployBody);
  }

  /// Dart implementation of [deriveCircleId] — the fallback when
  /// the Rust core cannot load.
  static String _deriveCircleIdDart(
      String ownerAddress, int deployNonce, String deployBody) {
    final payloadHash = _framedHash(
        'octra:circle_deploy_payload:v1', [utf8.encode(deployBody)]);
    final payloadHashHex =
        payloadHash.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final nonceBe = (ByteData(8)..setUint64(0, deployNonce))
        .buffer
        .asUint8List();
    final seed = _framedHash('octra:circle_deploy_id:v1',
        [utf8.encode(ownerAddress), nonceBe, utf8.encode(payloadHashHex)]);
    final b58 = base58Encode(seed);
    final String part;
    if (b58.length >= 44) {
      part = b58.substring(0, 44);
    } else if (b58.isEmpty) {
      part = '1' * 44;
    } else {
      final ext = StringBuffer(b58);
      var i = 0;
      while (ext.length < 44) {
        ext.write(b58[i % b58.length]);
        i++;
      }
      part = ext.toString().substring(0, 44);
    }
    return 'oct$part';
  }

  /// Deploys a new circle owned by the active wallet. Returns the
  /// derived circle id (valid as soon as the transaction lands).
  Future<({String circleId, RpcResponse res})> deployCircle({
    required bool sealed,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) {
      return (circleId: '', res: RpcResponse(0, 'No wallet', null));
    }
    final body = circleDeployBody(sealed: sealed);
    final txNonce = await _nextNonce(wallet);
    final circleId = deriveCircleId(wallet.address, txNonce, body);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": circleId,
      "amount": "0",
      "nonce": txNonce,
      "ou": circleDeployFeeOu.toString(),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "deploy_circle",
      "message": body,
    };
    final signed = await _signTxPayload(wallet, payload);
    final res = await rpc.sendTransaction(signed);
    return (circleId: circleId, res: res);
  }

  Future<RpcResponse> _putCircleAssetTx({
    required Wallet wallet,
    required String circleId,
    required String opType,
    required String encryptedData,
    required Map<String, dynamic> message,
    required int feeOu,
  }) async {
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": circleId,
      "amount": "0",
      "nonce": txNonce,
      "ou": feeOu.toString(),
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": opType,
      "encrypted_data": encryptedData,
      "message": jsonEncode(message),
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  void _throwIfRpcError(RpcResponse res, String what) {
    final err = rpc.rpcError(res);
    if (err != null) throw StateError('$what failed: $err');
  }

  /// Publishes one public asset to a circle. Assets over 2 MiB are
  /// split into `/.octra/chunks/...` resources plus a manifest, the
  /// layout webcli uses and the circle browser reassembles.
  /// Returns the put transaction hashes in submission order (the
  /// manifest / direct put last); existing callers may ignore it.
  Future<List<String>> putCircleAsset({
    required String circleId,
    required String path,
    required Uint8List bytes,
    required String contentType,
    void Function(String step)? onStep,
  }) async {
    final wallet = currentWallet;
    if (wallet == null) throw StateError('No wallet');
    if (bytes.length > circleAssetMaxBytes) {
      throw StateError('Asset exceeds the 32 MiB circle limit.');
    }
    final normalized = normalizeCircleResourcePath(path);
    if (bytes.length <= circleAssetDirectMaxBytes) {
      onStep?.call('Uploading $normalized');
      final res = await _putCircleAssetTx(
        wallet: wallet,
        circleId: circleId,
        opType: 'circle_asset_put',
        encryptedData: base64Encode(bytes),
        message: {'path': normalized, 'content_type': contentType},
        feeOu: circleAssetFeeOu(bytes.length),
      );
      _throwIfRpcError(res, 'Upload of $normalized');
      return [txHashOf(res) ?? ''];
    }
    final digest = crypto_hash.sha256.convert(bytes).toString();
    final txHashes = <String>[];
    final chunks = <Map<String, dynamic>>[];
    var index = 0;
    for (var offset = 0;
        offset < bytes.length;
        offset += circleAssetChunkBytes, index++) {
      final end = min(offset + circleAssetChunkBytes, bytes.length);
      final chunk = Uint8List.sublistView(bytes, offset, end);
      final chunkPath =
          '/.octra/chunks/$digest/${index.toString().padLeft(4, '0')}';
      onStep?.call('Uploading chunk ${index + 1} of $normalized');
      final res = await _putCircleAssetTx(
        wallet: wallet,
        circleId: circleId,
        opType: 'circle_asset_put',
        encryptedData: base64Encode(chunk),
        message: {'path': chunkPath, 'content_type': 'application/octet-stream'},
        feeOu: circleAssetFeeOu(chunk.length),
      );
      _throwIfRpcError(res, 'Upload of chunk $index');
      txHashes.add(txHashOf(res) ?? '');
      chunks.add({
        'path': chunkPath,
        'size_bytes': chunk.length.toString(),
        'sha256': crypto_hash.sha256.convert(chunk).toString(),
      });
    }
    final manifest = jsonEncode({
      'format': 'octra.circle.asset.chunks.v1',
      'content_type': contentType,
      'encoding': 'identity',
      'size_bytes': bytes.length.toString(),
      'sha256': digest,
      'chunks': chunks,
    });
    onStep?.call('Uploading manifest for $normalized');
    final manifestBytes = utf8.encode(manifest);
    final res = await _putCircleAssetTx(
      wallet: wallet,
      circleId: circleId,
      opType: 'circle_asset_put',
      encryptedData: base64Encode(manifestBytes),
      message: {
        'path': normalized,
        'content_type': 'application/vnd.octra.circle.chunks+json',
      },
      feeOu: circleAssetFeeOu(manifestBytes.length),
    );
    _throwIfRpcError(res, 'Upload of the manifest for $normalized');
    txHashes.add(txHashOf(res) ?? '');
    return txHashes;
  }

  /// Publishes one asset to a sealed circle: the bytes are
  /// encrypted on-device into an OCRS1 envelope and stored as
  /// ciphertext (single put; sealed assets are capped at 2 MiB in
  /// this build).
  Future<void> putCircleAssetSealed({
    required String circleId,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required String passphrase,
    String keyId = 'main',
  }) async {
    final wallet = currentWallet;
    if (wallet == null) throw StateError('No wallet');
    if (bytes.length > circleAssetDirectMaxBytes) {
      throw StateError('Sealed assets are limited to 2 MiB in this build.');
    }
    final normalized = normalizeCircleResourcePath(path);
    final sealed = await encryptSealedAsset(
      circleId: circleId,
      keyId: keyId,
      passphrase: passphrase,
      plaintext: bytes,
    );
    final b64Len = sealed.ciphertextB64.length;
    final rawLimit = ((b64Len + 3) ~/ 4) * 3;
    final res = await _putCircleAssetTx(
      wallet: wallet,
      circleId: circleId,
      opType: 'circle_asset_put_encrypted',
      encryptedData: sealed.ciphertextB64,
      message: {
        'path': normalized,
        'content_type': contentType,
        'key_id': keyId,
        'plaintext_hash': sealed.plaintextHash,
      },
      feeOu: circleAssetFeeOu(rawLimit),
    );
    _throwIfRpcError(res, 'Sealed upload of $normalized');
  }

  String? txHashOf(RpcResponse res) {
    final result = rpc.rpcResult(res);
    if (result is Map) {
      final hash = result['tx_hash'] ?? result['hash'];
      if (hash != null && hash.toString().isNotEmpty) return hash.toString();
    }
    return null;
  }

  // --- Swap (upstream webcli static/swap.js; devnet OCT <-> tUSD AMM) ---

  String swapReserveOctRaw = '0';
  String swapReserveTokenRaw = '0';
  String swapTokenBalanceRaw = '0';
  bool isSwapLoading = false;
  DateTime? _swapLoadedAt;

  /// True when reserves were never loaded or are older than 30 seconds.
  bool get swapReservesStale =>
      _swapLoadedAt == null ||
      DateTime.now().difference(_swapLoadedAt!) > const Duration(seconds: 30);

  Future<bool> loadSwapData() async {
    final wallet = currentWallet;
    if (wallet == null) return false;
    isSwapLoading = true;
    notifyListeners();
    var ok = false;
    try {
      final reserves = await rpc.contractCallViewRpc(
          kSwapAddress, 'get_reserves', const [], wallet.address);
      final reservesText = reserves?.toString() ?? '';
      final parts = reservesText.split(':');
      if (parts.length == 2) {
        swapReserveOctRaw = parts[0].trim();
        swapReserveTokenRaw = parts[1].trim();
        ok = (BigInt.tryParse(swapReserveOctRaw) ?? BigInt.zero) >
                BigInt.zero &&
            (BigInt.tryParse(swapReserveTokenRaw) ?? BigInt.zero) >
                BigInt.zero;
      }
      final balance = await rpc.contractCallViewRpc(
          kSwapTokenAddress, 'balance_of', [wallet.address], wallet.address);
      if (balance != null) swapTokenBalanceRaw = balance.toString();
      if (ok) _swapLoadedAt = DateTime.now();
    } catch (e) {
      debugPrint('Swap load error: $e');
    }
    isSwapLoading = false;
    notifyListeners();
    return ok;
  }

  /// Estimated swap output from the constant-product pool, in raw units.
  BigInt swapQuoteRaw(BigInt inputRaw, bool octToToken) {
    final reserveIn =
        BigInt.tryParse(octToToken ? swapReserveOctRaw : swapReserveTokenRaw) ??
            BigInt.zero;
    final reserveOut =
        BigInt.tryParse(octToToken ? swapReserveTokenRaw : swapReserveOctRaw) ??
            BigInt.zero;
    if (inputRaw <= BigInt.zero ||
        reserveIn <= BigInt.zero ||
        reserveOut <= BigInt.zero) {
      return BigInt.zero;
    }
    return (inputRaw * reserveOut) ~/ (reserveIn + inputRaw);
  }

  Future<RpcResponse> swapOctToToken(String humanAmount) async {
    final raw = _parseUnits(humanAmount, 6);
    if (raw == null || (int.tryParse(raw) ?? 0) <= 0) {
      return RpcResponse(0, "Invalid swap amount", null);
    }
    final res = await callContract(
      address: kSwapAddress,
      method: 'swap_oct_to_token',
      params: const [],
      amountRaw: raw,
      feeOu: kSwapFeeOu,
    );
    await loadSwapData();
    await refresh();
    return res;
  }

  Future<RpcResponse> swapTokenToOct(String humanAmount) async {
    final raw = _parseUnits(humanAmount, 6);
    final rawInt = raw == null ? null : int.tryParse(raw);
    if (rawInt == null || rawInt <= 0) {
      return RpcResponse(0, "Invalid swap amount", null);
    }
    // Upstream flow: grant the pool access to the token, then swap.
    final grant = await callContract(
      address: kSwapTokenAddress,
      method: 'grant',
      params: [kSwapAddress, rawInt],
      feeOu: kSwapGrantFeeOu,
    );
    if (rpc.rpcError(grant) != null) return grant;
    final res = await callContract(
      address: kSwapAddress,
      method: 'swap_token_to_oct',
      params: [rawInt],
      feeOu: kSwapFeeOu,
    );
    await loadSwapData();
    await refresh();
    return res;
  }

  // --- Bridge (upstream webcli static/bridge.js; OCT -> wOCT on Ethereum) ---

  List<Map<String, dynamic>> bridgeHistory = [];
  Map<String, dynamic>? bridgeStatusData;

  String _bridgeKey(Wallet wallet) =>
      'bridge_history_${wallet.address}_$networkProfileSync';

  Future<void> loadBridgeHistory() async {
    final wallet = currentWallet;
    if (wallet == null) return;
    try {
      final raw = await _storage.read(key: _bridgeKey(wallet));
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        bridgeHistory = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } else {
        bridgeHistory = [];
      }
    } catch (e) {
      debugPrint('Bridge history load error: $e');
      bridgeHistory = [];
    }
    notifyListeners();
  }

  Future<void> _saveBridgeHistory() async {
    final wallet = currentWallet;
    if (wallet == null) return;
    await _storage.write(
        key: _bridgeKey(wallet), value: jsonEncode(bridgeHistory));
  }

  Future<void> refreshBridgeStatus() async {
    final status = await rpc.bridgeSignerCall('bridgeStatus', const []);
    if (status is Map) {
      bridgeStatusData = Map<String, dynamic>.from(status);
      notifyListeners();
    }
  }

  Future<RpcResponse> bridgeLockToEth(
      String ethRecipient, String humanAmount) async {
    final recipient = ethRecipient.trim();
    if (!RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(recipient)) {
      return RpcResponse(0, "Invalid Ethereum address", null);
    }
    // R-1 hardening: a mixed-case recipient whose EIP-55 checksum
    // fails is blocked here — in the controller, so every caller
    // (Exchange card, Studio Chain Tools, the agent tools) is
    // covered. Un-checksummed spellings pass this layer; the
    // interactive UIs warn before submitting.
    if (checkEthRecipient(recipient) == EthRecipientCheck.invalidChecksum) {
      return RpcResponse(
          0,
          "This address has an invalid checksum — a character is "
          "likely wrong. Sending here could lock your OCT permanently.",
          null);
    }
    final raw = _parseUnits(humanAmount, 6);
    if (raw == null || (int.tryParse(raw) ?? 0) <= 0) {
      return RpcResponse(0, "Invalid bridge amount", null);
    }
    final res = await callContract(
      address: kBridgeVaultAddress,
      method: 'lock_to_eth',
      params: [recipient],
      amountRaw: raw,
      feeOu: kBridgeFeeOu,
    );
    if (rpc.rpcError(res) == null) {
      await loadBridgeHistory();
      bridgeHistory.insert(0, {
        'tx_hash': txHashOf(res) ?? '',
        'amount_raw': raw,
        'recipient': recipient,
        'status': 'locked',
        'epoch': null,
        'created_at': DateTime.now().toIso8601String(),
      });
      await _saveBridgeHistory();
      notifyListeners();
    }
    return res;
  }

  /// Re-check one bridge entry: resolve its epoch from the Octra tx, then ask
  /// the signer for the bridge header. When the header carries messages the
  /// wOCT is claimable on Ethereum (claim itself happens in an EVM wallet).
  Future<void> refreshBridgeEntry(Map<String, dynamic> entry) async {
    try {
      if (entry['epoch'] == null) {
        final hash = entry['tx_hash']?.toString() ?? '';
        if (hash.isEmpty) return;
        final txRes = await rpc.getTx(hash);
        final result = rpc.rpcResult(txRes);
        dynamic epoch;
        if (result is Map) {
          epoch = result['epoch'] ??
              (result['tx'] is Map ? result['tx']['epoch'] : null) ??
              (result['transaction'] is Map
                  ? result['transaction']['epoch']
                  : null);
        }
        if (epoch == null) {
          entry['last_error'] = 'tx not finalized yet';
          notifyListeners();
          return;
        }
        entry['epoch'] = epoch;
      }
      final header =
          await rpc.bridgeSignerCall('bridgeHeader', [entry['epoch']]);
      if (header is Map) {
        final count =
            int.tryParse(header['message_count']?.toString() ?? '0') ?? 0;
        if (count > 0) entry['status'] = 'claimable';
        entry['last_error'] = null;
      } else {
        entry['last_error'] = 'signer unreachable';
      }
      entry['last_checked'] = DateTime.now().toIso8601String();
      await _saveBridgeHistory();
      notifyListeners();
    } catch (e) {
      debugPrint('Bridge refresh error: $e');
    }
  }

  // --- Bridge back (wOCT -> OCT) ---
  //
  // The reverse of bridgeLockToEth, mirroring upstream bridge.js
  // doReverse: the user approves + burns wOCT in their EVM wallet
  // (Ethereum mainnet), and the bridge unlocks the OCT on Octra
  // automatically (~2 min). This app builds the exact calldata,
  // then tracks the burn and the unlock.

  static String _ethUint(BigInt v) => v.toRadixString(16).padLeft(64, '0');

  /// ERC-20 approve calldata: let the bridge contract spend the
  /// wOCT that is about to be burned. '' on a bad amount.
  ///
  /// Rust core slice 5: Rust primary, Dart fallback, byte-identical
  /// calldata (fixture-pinned in the crate's tx_vectors tests).
  String bridgeBackApproveCalldata(String humanAmount,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest && !humanAmount.contains('\x00')) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final calldata = native.bridgeBackApproveCalldata(humanAmount);
        if (calldata != null) return calldata;
      } else {
        logRustCoreFallbackOnce('bridge approve calldata');
      }
    }
    return _bridgeBackApproveCalldataDart(humanAmount);
  }

  /// Dart implementation of [bridgeBackApproveCalldata] — the
  /// fallback when the Rust core cannot load.
  String _bridgeBackApproveCalldataDart(String humanAmount) {
    final raw = _parseUnits(humanAmount, 6,
        forceDartFallbackForTest: true);
    if (raw == null || (int.tryParse(raw) ?? 0) <= 0) return '';
    final spender =
        kBridgeEthContract.substring(2).toLowerCase().padLeft(64, '0');
    return '0x095ea7b3$spender${_ethUint(BigInt.parse(raw))}';
  }

  /// Bridge burn calldata: burn wOCT and name the Octra address
  /// that receives the unlocked OCT. ABI-encodes (string, uint)
  /// exactly like upstream's abiEncodeStringUint. '' on bad input.
  ///
  /// Rust core slice 5: Rust primary, Dart fallback, byte-identical
  /// calldata. Non-ASCII recipients always take the Dart path
  /// (Dart encodes UTF-16 code units; Rust encodes UTF-8 bytes —
  /// identical for ASCII, which every real Octra address is).
  String bridgeBackBurnCalldata(String octraRecipient, String humanAmount,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest &&
        !humanAmount.contains('\x00') &&
        octraRecipient.codeUnits.every((c) => c >= 0x21 && c <= 0x7e) &&
        octraRecipient.trim() == octraRecipient) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final calldata =
            native.bridgeBackBurnCalldata(octraRecipient, humanAmount);
        if (calldata != null) return calldata;
      } else {
        logRustCoreFallbackOnce('bridge burn calldata');
      }
    }
    return _bridgeBackBurnCalldataDart(octraRecipient, humanAmount);
  }

  /// Dart implementation of [bridgeBackBurnCalldata] — the
  /// fallback when the Rust core cannot load.
  String _bridgeBackBurnCalldataDart(
      String octraRecipient, String humanAmount) {
    final raw = _parseUnits(humanAmount, 6,
        forceDartFallbackForTest: true);
    final recip = octraRecipient.trim();
    if (raw == null || (int.tryParse(raw) ?? 0) <= 0 || recip.isEmpty) {
      return '';
    }
    final strHex = recip.codeUnits
        .map((c) => c.toRadixString(16).padLeft(2, '0'))
        .join();
    final paddedStr = strHex.padRight(
        ((strHex.length + 63) ~/ 64) * 64, '0');
    return '0xe3e3aed0'
        '${_ethUint(BigInt.from(0x40))}'
        '${_ethUint(BigInt.parse(raw))}'
        '${_ethUint(BigInt.from(recip.length))}'
        '$paddedStr';
  }

  /// Record a submitted burn so the unlock can be tracked.
  /// Returns an error string, or null on success.
  Future<String?> bridgeBackRecord({
    required String burnTxHash,
    required String recipient,
    required String humanAmount,
  }) async {
    final hash = burnTxHash.trim();
    if (!RegExp(r'^0x[0-9a-fA-F]{64}$').hasMatch(hash)) {
      return 'That does not look like an Ethereum tx hash (0x + 64 hex).';
    }
    final raw = _parseUnits(humanAmount, 6);
    if (raw == null || (int.tryParse(raw) ?? 0) <= 0) {
      return 'Invalid amount.';
    }
    double? balanceBefore;
    try {
      final bn = await rpc.getBalanceAndNonce(recipient.trim());
      balanceBefore = (bn['balance'] as num?)?.toDouble();
    } catch (_) {}
    bridgeHistory.insert(0, {
      'direction': 'e2o',
      'burn_tx_hash': hash,
      'recipient': recipient.trim(),
      'amount_raw': raw,
      'status': 'burn_pending',
      'balance_before': balanceBefore,
      'created_at': DateTime.now().toIso8601String(),
    });
    await _saveBridgeHistory();
    notifyListeners();
    return null;
  }

  /// Re-check one bridge-back entry: the Ethereum receipt first,
  /// then (once burned) whether the OCT unlock has landed for the
  /// recipient, by comparing balances.
  Future<void> refreshBridgeBackEntry(Map<String, dynamic> entry) async {
    try {
      final hash = entry['burn_tx_hash']?.toString() ?? '';
      if (hash.isEmpty) return;
      if (entry['status'] == 'burn_pending' ||
          entry['status'] == 'burned' ||
          entry['last_error'] != null) {
        final eth = RpcClient(baseUrl: kEthRpcUrl);
        try {
          final res = await eth.rpcCall('eth_getTransactionReceipt', [hash]);
          final result = res.json is Map ? (res.json as Map)['result'] : null;
          if (result is Map) {
            final status = result['status']?.toString();
            if (status == '0x0') {
              entry['status'] = 'failed';
              entry['last_error'] = 'burn tx reverted on Ethereum';
            } else if (status == '0x1') {
              entry['status'] = 'burned';
              entry['last_error'] = null;
            }
          } else {
            entry['last_error'] = 'waiting for ETH confirmation';
          }
        } finally {
          eth.close();
        }
      }
      if (entry['status'] == 'burned') {
        final before = (entry['balance_before'] as num?)?.toDouble();
        final rawAmt = int.tryParse(entry['amount_raw']?.toString() ?? '');
        final recip = entry['recipient']?.toString() ?? '';
        if (before != null && rawAmt != null && recip.isNotEmpty) {
          final bn = await rpc.getBalanceAndNonce(recip);
          final now = (bn['balance'] as num?)?.toDouble() ?? 0;
          if (now + 0.000001 >= before + rawAmt / 1000000.0) {
            entry['status'] = 'unlocked';
          }
        }
      }
      entry['last_checked'] = DateTime.now().toIso8601String();
      await _saveBridgeHistory();
      notifyListeners();
    } catch (e) {
      debugPrint('Bridge-back refresh error: $e');
    }
  }

  // --- HD derived accounts (upstream /api/wallet/derive) ---

  /// Derive the next account from the current wallet's seed phrase and add
  /// it as a separate wallet entry. Returns the new wallet, or null when the
  /// current wallet has no seed phrase (imported by private key).
  Future<Wallet?> deriveNextAccount() async {
    final wallet = currentWallet;
    final mnemonic = wallet?.mnemonic;
    if (wallet == null || mnemonic == null || mnemonic.isEmpty) return null;
    var nextIndex = 0;
    for (final w in wallets) {
      if (w.mnemonic == mnemonic && w.accountIndex >= nextIndex) {
        nextIndex = w.accountIndex + 1;
      }
    }
    final data = await compute(_deriveAccountWorker, {
      'mnemonic': mnemonic,
      'account': nextIndex,
    });
    await addWallet(
        data['address']!, data['privateKeyBase64']!, mnemonic, nextIndex);
    final created = wallets.where((w) => w.address == data['address']).toList();
    if (created.isEmpty) return null;
    await updateWallet(created.first.address, name: 'Account ${nextIndex + 1}');
    return wallets.firstWhere((w) => w.address == data['address']);
  }

  // --- Address book ---

  List<Map<String, String>> contacts = [];

  Future<void> loadContacts() async {
    try {
      final raw = await _storage.read(key: 'address_book_v1');
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        contacts = list
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v.toString())))
            .toList();
      }
    } catch (e) {
      debugPrint('Contacts load error: $e');
    }
    notifyListeners();
  }

  /// Saves a contact. Returns false (and changes nothing) when the name is
  /// empty or the address fails the same soft sanity check the send flows
  /// use, so the UI can keep the input and tell the user why.
  Future<bool> addContact(String name, String address) async {
    final cleanAddress = address.trim();
    if (name.trim().isEmpty || cleanAddress.isEmpty) return false;
    if (!isPlausibleOctraAddress(cleanAddress)) {
      return false;
    }
    contacts.removeWhere((c) => c['address'] == cleanAddress);
    contacts.add({'name': name.trim(), 'address': cleanAddress});
    await _storage.write(key: 'address_book_v1', value: jsonEncode(contacts));
    notifyListeners();
    return true;
  }

  Future<void> removeContact(String address) async {
    contacts.removeWhere((c) => c['address'] == address);
    await _storage.write(key: 'address_book_v1', value: jsonEncode(contacts));
    notifyListeners();
  }

  // --- Pending stealth claims (persisted per wallet + network) ---

  List<Map<String, dynamic>> pendingClaims = [];

  /// Stealth scan state for the Claims sheet: a scan walks the node's
  /// paged outputs endpoint, so it reports real progress and can be
  /// cancelled between pages instead of trapping the UI.
  bool isScanningStealth = false;
  int stealthScanChecked = 0;
  int _stealthScanGeneration = 0;

  void cancelStealthScan() {
    _stealthScanGeneration++;
  }

  String _pendingClaimsKey(Wallet wallet) =>
      'pending_claims_${wallet.address}_$networkProfileSync';

  Future<void> loadPendingClaims() async {
    final wallet = currentWallet;
    if (wallet == null) return;
    try {
      final raw = await _storage.read(key: _pendingClaimsKey(wallet));
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        pendingClaims = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } else {
        pendingClaims = [];
      }
    } catch (e) {
      debugPrint('Pending claims load error: $e');
      pendingClaims = [];
    }
    notifyListeners();
  }

  Future<void> _savePendingClaims() async {
    final wallet = currentWallet;
    if (wallet == null) return;
    await _storage.write(
        key: _pendingClaimsKey(wallet), value: jsonEncode(pendingClaims));
  }

  bool get hasPendingClaims => pendingClaims.isNotEmpty;

  /// ENCRYPT BALANCE
  Future<RpcResponse> encryptMoney(double amount) async {
    if (currentWallet == null) return RpcResponse(0, "No wallet", null);
    final wallet = currentWallet!;
    await refresh(); // ensure encryptedRaw is up to date

    final amountRaw = (amount * 1000000).toInt();
    if (amountRaw <= 0) return RpcResponse(0, "Invalid amount", null);
    if (!nativeCore.isAvailable) {
      return RpcResponse(0, "Native PVAC core is not available", null);
    }

    final registered = await ensurePvacRegisteredShared(
        wallet: wallet, checkOnly: true, showProgress: false);
    if (!registered) {
      return RpcResponse(
          0, lastPvacRegistrationError ?? "PVAC registration failed", null);
    }

    final pvacResult = await _runPvacTask(
      'Preparing encrypt proof',
      () => pvacWorker.encryptBalance(
        privateKeyBase64: wallet.privateKeyBase64,
        amountRaw: amountRaw,
      ),
      timeout: const Duration(minutes: 10),
    );

    final encryptedData = jsonEncode(pvacResult['encrypted_data']);
    final tx = await _buildSelfPrivacyTx(
      wallet: wallet,
      amountRaw: amountRaw,
      opType: 'encrypt',
      encryptedData: encryptedData,
      ou: await recommendedFeeRaw('encrypt'),
    );

    final res = await rpc.sendTransaction(tx);
    await refresh();
    return res;
  }

  /// DECRYPT BALANCE
  Future<RpcResponse> decryptMoney(double amount) async {
    if (currentWallet == null) return RpcResponse(0, "No wallet", null);
    final wallet = currentWallet!;
    await refresh();

    final currentRaw = encryptedRaw;
    final amountRaw = (amount * 1000000).toInt();

    if (currentRaw < amountRaw) {
      return RpcResponse(0, "Insufficient encrypted balance", null);
    }
    if (!nativeCore.isAvailable) {
      return RpcResponse(0, "Native PVAC core is not available", null);
    }

    final cipher = await _fetchEncryptedCipher(wallet);
    if (cipher == null || cipher == '0') {
      return RpcResponse(0, "No encrypted cipher available", null);
    }

    final registered = await ensurePvacRegisteredShared(
        wallet: wallet, checkOnly: true, showProgress: false);
    if (!registered) {
      return RpcResponse(
          0, lastPvacRegistrationError ?? "PVAC registration failed", null);
    }

    final pvacResult = await _runPvacTask(
      'Preparing decrypt proof',
      () => pvacWorker.decryptBalance(
        privateKeyBase64: wallet.privateKeyBase64,
        amountRaw: amountRaw,
        currentCipher: cipher,
        currentBalanceRaw: currentRaw,
      ),
      timeout: const Duration(minutes: 10),
    );

    final encryptedData = jsonEncode(pvacResult['encrypted_data']);
    final tx = await _buildSelfPrivacyTx(
      wallet: wallet,
      amountRaw: amountRaw,
      opType: 'decrypt',
      encryptedData: encryptedData,
      ou: await recommendedFeeRaw('decrypt'),
    );

    final res = await rpc.sendTransaction(tx);
    await refresh();
    return res;
  }

  /// CREATE PRIVATE TRANSFER
  Future<RpcResponse> makePrivateTransfer(String toAddr, double amount) async {
    if (currentWallet == null) return RpcResponse(0, "No wallet", null);
    final wallet = currentWallet!;

    await _runTimedStage('Refreshing wallet state', refresh,
        timeout: const Duration(seconds: 90));
    final amountRaw = (amount * 1000000).toInt();
    if (amountRaw <= 0) return RpcResponse(0, "Invalid amount", null);
    if (encryptedRaw < amountRaw) {
      return RpcResponse(0, "Insufficient encrypted balance", null);
    }
    if (!nativeCore.isAvailable) {
      return RpcResponse(0, "Native PVAC core is not available", null);
    }

    final toPubKey = await _runTimedStage(
      'Fetching recipient public key',
      () => rpc.getPublicKey(toAddr),
      timeout: const Duration(seconds: 30),
    );
    if (toPubKey == null || toPubKey.isEmpty) {
      return RpcResponse(0, "Recipient public key not found", null);
    }

    final cipher = await _runTimedStage(
      'Loading encrypted balance cipher',
      () => _fetchEncryptedCipher(wallet),
      timeout: const Duration(seconds: 30),
    );
    if (cipher == null || cipher == '0') {
      return RpcResponse(0, "No encrypted cipher available", null);
    }

    final registered = await ensurePvacRegisteredShared(
      wallet: wallet,
      checkOnly: true,
      showProgress: false,
    );
    if (!registered) {
      return RpcResponse(
          0, lastPvacRegistrationError ?? "PVAC registration failed", null);
    }

    final stealth = await _runPvacTask(
      'Preparing stealth transfer',
      () => pvacWorker.stealthPrepareSend(
        privateKeyBase64: wallet.privateKeyBase64,
        recipientAddress: toAddr,
        recipientPublicKeyBase64: toPubKey,
        amountRaw: amountRaw,
        currentCipher: cipher,
        currentBalanceRaw: encryptedRaw,
      ),
      timeout: const Duration(minutes: 10),
    );

    final tx = await _buildPrivacyTx(
      wallet: wallet,
      to: 'stealth',
      amountRaw: 0,
      opType: 'stealth',
      encryptedData: jsonEncode(stealth['encrypted_data']),
      ou: await recommendedFeeRaw('stealth'),
    );
    final res = await rpc.sendTransaction(tx);
    await refresh();
    return res;
  }

  /// CLAIM PRIVATE TRANSFER
  Future<bool> claimTransfer(
      String transferId, String ephPubKey, String encryptedAmount) async {
    final claims = await scanStealthTransfers();
    final claim = claims.firstWhere(
      (item) => item['id'].toString() == transferId,
      orElse: () => <String, dynamic>{},
    );
    if (claim.isEmpty) return false;
    final res = await claimStealthTransfer(claim);
    return rpc.rpcError(res) == null;
  }

  Future<List<Map<String, dynamic>>> scanStealthTransfers() async {
    final wallet = currentWallet;
    if (wallet == null || !nativeCore.isAvailable) return pendingClaims;
    await refreshPvacCapability();
    _syncPvacProfile();

    final generation = ++_stealthScanGeneration;
    bool cancelled() =>
        generation != _stealthScanGeneration || !_isActiveWallet(wallet);

    // Resume cursor: outputs arrive newest-first with descending ids,
    // so a scan can stop as soon as it reaches ids it has already seen.
    // First-ever scan walks the full history once.
    final cursorKey =
        'stealth_cursor_${wallet.address}_$networkProfileSync';
    final seenUpTo =
        int.tryParse(await _storage.read(key: cursorKey) ?? '') ?? -1;
    var maxSeenId = seenUpTo;

    isScanningStealth = true;
    stealthScanChecked = 0;
    notifyListeners();

    final found = <Map<String, dynamic>>[];
    try {
      int? beforeId;
      var useLegacy = false;
      var caughtUp = false;
      for (var pageIndex = 0; pageIndex < 1024 && !caughtUp; pageIndex++) {
        if (cancelled()) return pendingClaims;

        final List<dynamic> outputs;
        var hasMore = false;
        if (useLegacy) {
          outputs = await rpc.getStealthOutputsRpc();
        } else {
          Map<String, dynamic>? page;
          String? pageError;
          // Gateway capacity errors are transient: retry the same page
          // a few times before giving up. A missing method is not an
          // error at all — it just means an older node, so fall back.
          for (var attempt = 0; attempt < 3 && page == null; attempt++) {
            if (attempt > 0) {
              await Future.delayed(const Duration(milliseconds: 800));
              if (cancelled()) return pendingClaims;
            }
            final result =
                await rpc.getStealthOutputsPageRpc(beforeId: beforeId);
            page = result.page;
            pageError = result.error;
            if (page == null &&
                (pageError ?? '').toLowerCase().contains('not found')) {
              useLegacy = true;
              break;
            }
          }
          if (useLegacy) continue;
          if (page == null) {
            throw StateError(pageError ?? 'Stealth scan request failed');
          }
          final rawOutputs = page['outputs'];
          outputs = rawOutputs is List ? rawOutputs : const [];
          hasMore = page['has_more'] == true;
          final next = page['next_before_id'];
          final nextId = next is int ? next : int.tryParse('$next');
          if (hasMore) {
            if (nextId == null || (beforeId != null && nextId >= beforeId)) {
              throw StateError('Stealth scan cursor did not advance');
            }
            beforeId = nextId;
          }
        }

        if (outputs.isEmpty) break;

        // Track the walk and stop early once this page is entirely
        // outputs a previous scan already covered.
        var pageMinId = -1;
        var pageMaxId = -1;
        for (final o in outputs) {
          if (o is Map) {
            final id = int.tryParse('${o['id']}') ?? -1;
            if (id >= 0) {
              if (pageMaxId < 0 || id > pageMaxId) pageMaxId = id;
              if (pageMinId < 0 || id < pageMinId) pageMinId = id;
            }
          }
        }
        if (pageMaxId > maxSeenId) maxSeenId = pageMaxId;

        final result = await pvacWorker.stealthScanOutputs(
          privateKeyBase64: wallet.privateKeyBase64,
          outputs: outputs,
        );
        stealthScanChecked += outputs.length;
        notifyListeners();
        final claims = result['claims'];
        if (claims is List) {
          found.addAll(claims
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item)));
        }

        if (useLegacy || !hasMore) break;
        if (seenUpTo >= 0 && pageMinId >= 0 && pageMinId <= seenUpTo) {
          caughtUp = true;
        }
      }
    } finally {
      if (generation == _stealthScanGeneration) {
        isScanningStealth = false;
        notifyListeners();
      }
    }

    if (cancelled()) return pendingClaims;

    // Merge with previously found unclaimed transfers (a resumed scan
    // does not re-walk old outputs, so they must not be dropped),
    // dedupe by output id, persist, and advance the cursor.
    final byId = <String, Map<String, dynamic>>{};
    for (final claim in pendingClaims) {
      byId[claim['id']?.toString() ?? ''] = claim;
    }
    for (final claim in found) {
      byId[claim['id']?.toString() ?? ''] = claim;
    }
    byId.remove('');
    pendingClaims = byId.values.toList();
    await _savePendingClaims();
    if (maxSeenId > seenUpTo) {
      await _storage.write(key: cursorKey, value: '$maxSeenId');
    }
    notifyListeners();
    return pendingClaims;
  }

  Future<RpcResponse> claimStealthTransfer(Map<String, dynamic> claim) async {
    final wallet = currentWallet;
    if (wallet == null) return RpcResponse(0, "No wallet", null);
    if (!nativeCore.isAvailable) {
      return RpcResponse(0, "Native PVAC core is not available", null);
    }

    final amountRaw = int.tryParse(claim['amount_raw']?.toString() ?? '0') ?? 0;
    final claimSecret = claim['claim_secret']?.toString() ?? '';
    final blinding = claim['blinding_b64']?.toString() ??
        claim['blinding']?.toString() ??
        '';
    if (amountRaw <= 0 || claimSecret.isEmpty || blinding.isEmpty) {
      return RpcResponse(0, "Invalid claim payload", null);
    }

    final registered = await ensurePvacRegisteredShared(
        wallet: wallet, checkOnly: true, showProgress: false);
    if (!registered) {
      return RpcResponse(
          0, lastPvacRegistrationError ?? "PVAC registration failed", null);
    }

    final prepared = await _runPvacTask(
      'Preparing claim proof',
      () => pvacWorker.stealthPrepareClaim(
        privateKeyBase64: wallet.privateKeyBase64,
        outputId: claim['id'],
        amountRaw: amountRaw,
        claimSecret: claimSecret,
        blindingBase64: blinding,
      ),
      timeout: const Duration(minutes: 5),
    );

    final tx = await _buildPrivacyTx(
      wallet: wallet,
      to: wallet.address,
      amountRaw: 0,
      opType: 'claim',
      encryptedData: jsonEncode(prepared['encrypted_data']),
      ou: await recommendedFeeRaw('claim'),
    );
    final res = await rpc.sendTransaction(tx);
    if (rpc.rpcError(res) == null) {
      pendingClaims.removeWhere(
          (item) => item['id']?.toString() == claim['id']?.toString());
      await _savePendingClaims();
      notifyListeners();
    }
    await refresh();
    return res;
  }

  void registerCurrentPvacInBackground() {
    final wallet = currentWallet;
    if (wallet == null || !nativeCore.isAvailable) return;
    if (_pvacRegistrationInFlight.contains(wallet.address)) return;
    // A failed background attempt backs off: refresh() calls this on
    // every balance update, and without a cooldown a registration that
    // cannot succeed on this network would re-run the full key
    // generation on every refresh, forever. The explicit menu action
    // is not gated — it always tries immediately.
    final failedAt = _pvacRegistrationFailedAt[wallet.address];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < const Duration(minutes: 30)) {
      return;
    }
    _pvacRegistrationInFlight.add(wallet.address);
    Future.delayed(const Duration(milliseconds: 350), () async {
      try {
        final ok = await ensurePvacRegisteredShared(
            wallet: wallet, showProgress: false);
        if (ok) {
          _pvacRegistrationFailedAt.remove(wallet.address);
        } else {
          _pvacRegistrationFailedAt[wallet.address] = DateTime.now();
        }
      } catch (e) {
        _pvacRegistrationFailedAt[wallet.address] = DateTime.now();
        debugPrint(
            "Background PVAC registration failed for ${wallet.address}: $e");
      } finally {
        _pvacRegistrationInFlight.remove(wallet.address);
      }
    });
  }

  /// Why the last registration attempt failed, in user-presentable terms.
  /// Set by [ensurePvacRegistered] at every failure point.
  String? lastPvacRegistrationError;

  final Map<String, Future<bool>> _pvacRegistrationFutures = {};

  /// Joins any in-flight registration for the wallet instead of starting a
  /// second one: the background attempt, the menu action, Encrypt and
  /// Decrypt all share a single attempt per address.
  Future<bool> ensurePvacRegisteredShared({
    Wallet? wallet,
    bool showProgress = true,
    bool checkOnly = false,
  }) {
    final target = wallet ?? currentWallet;
    if (target == null || !nativeCore.isAvailable) {
      lastPvacRegistrationError = 'Native PVAC core is not available';
      return Future.value(false);
    }
    // Check-only attempts are never shared: a send must not join (or be
    // joined by) a full registration attempt with different semantics.
    if (checkOnly) {
      return ensurePvacRegistered(
          wallet: target, showProgress: showProgress, checkOnly: true);
    }
    final existing = _pvacRegistrationFutures[target.address];
    if (existing != null) return existing;
    final future =
        ensurePvacRegistered(wallet: target, showProgress: showProgress);
    _pvacRegistrationFutures[target.address] = future;
    future.whenComplete(() => _pvacRegistrationFutures.remove(target.address));
    return future;
  }

  String _pvacCacheKey(String address) => '$address|$activePvacProfile';

  bool _isPvacCached(String address) {
    final t = _pvacRegistrationCache[_pvacCacheKey(address)];
    return t != null &&
        DateTime.now().difference(t) < const Duration(minutes: 5);
  }

  Future<bool> ensurePvacRegistered({
    Wallet? wallet,
    bool showProgress = true,
    bool checkOnly = false,
  }) async {
    wallet ??= currentWallet;
    if (wallet == null || !nativeCore.isAvailable) return false;
    if (wallet.watchOnly || wallet.privateKeyBase64.isEmpty) {
      // Watch-only wallets have no PVAC key to register.
      return false;
    }

    // The node's own generation decides the profile (and therefore
    // which local key we derive and which registration route we
    // take) — never the network name alone.
    await refreshPvacCapability();
    _syncPvacProfile();

    // Fast path: skip key derivation + RPC check if recently confirmed.
    if (_isPvacCached(wallet.address)) {
      _setPvacKeyState('ready');
      return true;
    }

    final activeWallet = wallet;

    final registration = await _runPvacTask(
      'Registering PVAC key',
      () => pvacWorker.registerPubkey(
        privateKeyBase64: activeWallet.privateKeyBase64,
      ),
      showProgress: showProgress,
      timeout: const Duration(seconds: 240),
      hint: 'Generating your encryption key on this device. '
          'This is a one-time setup — keep the app open.',
    );
    final localPvacPubkey = registration['pubkey_b64']?.toString();
    final aesKatHex = registration['aes_kat_hex']?.toString() ?? '';
    if (localPvacPubkey == null || localPvacPubkey.isEmpty) {
      lastPvacRegistrationError =
          'The PVAC key could not be generated on this device';
      _setPvacKeyState('setup');
      return false;
    }

    final remote = await rpc.getPvacPubkeyRpc(wallet.address);
    final remotePvacPubkey = remote?['pvac_pubkey']?.toString();

    // pvac_ser gate: a registered key that does not even parse
    // is a different problem from a different-seed key — say so
    // honestly instead of reporting a seed conflict. Any
    // version is accepted here (legacy keys legitimately exist
    // on extended nodes mid-migration); only structure is
    // checked, and only when it differs from our local key.
    if (remotePvacPubkey != null &&
        remotePvacPubkey.isNotEmpty &&
        remotePvacPubkey != 'null' &&
        remotePvacPubkey != localPvacPubkey) {
      try {
        validatePvacPubkeyBase64(remotePvacPubkey);
      } on PvacSerException catch (e) {
        lastPvacRegistrationError =
            'The PVAC key registered for this address is malformed '
            '($e). Private features cannot use it.';
        _setPvacKeyState('conflict');
        return false;
      }
    }

    // On an extended node, read the account's migration status once:
    // it distinguishes a legacy-key account (guided stop) from a
    // genuine different-seed conflict, and the key_switch route
    // below reuses it instead of asking twice. A failed read falls
    // through to the existing logic; the submit path re-checks.
    Map<String, dynamic>? migrationStatus;
    if (activePvacProfile == 'extended' &&
        remotePvacPubkey != localPvacPubkey) {
      try {
        migrationStatus = await pvacMigrationStatus(wallet.address);
      } catch (e) {
        debugPrint('PVAC migration status read failed: $e');
      }
      if (migrationStatus != null &&
          pvacStatusShowsLegacyState(migrationStatus)) {
        lastPvacRegistrationError = pvacLegacyMigrationGuidance;
        _setPvacKeyState('migration');
        return false;
      }
    }

    if (remotePvacPubkey == localPvacPubkey) {
      _pvacRegistrationCache[_pvacCacheKey(wallet.address)] =
          DateTime.now();
      lastPvacRegistrationError = null;
      _setPvacKeyState('ready');
      return true;
    }
    if (remotePvacPubkey != null &&
        remotePvacPubkey.isNotEmpty &&
        remotePvacPubkey != 'null') {
      debugPrint("PVAC key conflict for ${wallet.address}");
      lastPvacRegistrationError =
          'This address already has a PVAC key registered from a different '
          'seed. Private features only work with the wallet that registered '
          'the original key.';
      _setPvacKeyState('conflict');
      return false;
    }

    if (checkOnly) {
      // Send flows never register mid-transaction (the official client
      // refuses the same way and asks for the upgrade as its own step).
      // Registration is an explicit one-time action: the menu's
      // "Register PVAC Key" runs it with its own progress.
      lastPvacRegistrationError =
          'Your encryption key is not set up on this network yet. '
          'Tap "Set up" on the Private Balance card (or "Register PVAC Key" '
          'in the menu) once, then try again.';
      _setPvacKeyState('setup');
      return false;
    }

    // Extended-generation nodes (devnet, and mainnet since its v3
    // upgrade) refuse the legacy registration RPC and require a
    // canonical key_switch transaction; only a legacy node still
    // takes the RPC. Route by the capability-derived profile.
    final RpcResponse res;
    if (activePvacProfile == 'extended') {
      res = await _submitPvacKeySwitch(
        wallet,
        localPvacPubkey,
        aesKatHex,
        showProgress: showProgress,
        migrationStatus: migrationStatus,
      );
    } else {
      final publicKeyBase64 = await _walletPublicKeyBase64(wallet);
      final rawPvacPubkey = base64Decode(localPvacPubkey);
      final pvacHash = crypto_hash.sha256.convert(rawPvacPubkey).toString();
      final signature = await _signMessageBase64(
        wallet,
        "register_pvac|${wallet.address}|$pvacHash",
      );
      res = await rpc.registerPvacPubkeyRpc(
        wallet.address,
        localPvacPubkey,
        signature,
        publicKeyBase64,
        aesKatHex,
      );
    }

    if (rpc.rpcError(res) == null) {
      _pvacRegistrationCache[_pvacCacheKey(wallet.address)] =
          DateTime.now();
      lastPvacRegistrationError = null;
      _setPvacKeyState('ready');
      return true;
    }
    final error = rpc.rpcError(res) ?? res.text;
    final alreadyRegistered = error.contains('already registered');
    if (alreadyRegistered) {
      _pvacRegistrationCache[_pvacCacheKey(wallet.address)] =
          DateTime.now();
      lastPvacRegistrationError = null;
      _setPvacKeyState('ready');
    } else if (error == pvacLegacyMigrationGuidance) {
      // Guided stop from the key_switch route: show it verbatim.
      lastPvacRegistrationError = error;
      _setPvacKeyState('migration');
    } else {
      lastPvacRegistrationError = 'The network rejected the PVAC key: $error';
      _setPvacKeyState('setup');
    }
    return alreadyRegistered;
  }

  /// Canonical PVAC registration for the extended profile (v3 node
  /// generation — devnet, and mainnet since its upgrade): a signed
  /// `key_switch` transaction to the wallet's own
  /// address, mirroring webcli's fill_pvac_key_switch_tx. The
  /// migration status decides the route and the proof policy:
  /// proof_math "wide" selects the wide scalar rule, and proof_key
  /// requires the owner cipher + proof, produced by the native core
  /// (seeded encryption of 0 and its bound amount proof, blinded by
  /// sha256("octra:pvac:key_owner" || 0x00 || address)).
  ///
  /// Only the direct route is supported: no registered key and no
  /// encrypted balance to migrate. Accounts holding PVAC state that
  /// needs the cipher-proof migration get a plain-language stop —
  /// this build does not produce those proofs.
  Future<RpcResponse> _submitPvacKeySwitch(
    Wallet wallet,
    String localPvacPubkey,
    String aesKatHex, {
    bool showProgress = true,
    Map<String, dynamic>? migrationStatus,
  }) async {
    Map<String, dynamic> status;
    if (migrationStatus != null) {
      status = migrationStatus;
    } else {
      final statusRes =
          await rpc.rpcCall('octra_pvacMigrationStatus', [wallet.address]);
      final statusErr = rpc.rpcError(statusRes);
      if (statusErr != null) return RpcResponse(0, statusErr, null);
      final result = rpc.rpcResult(statusRes);
      if (result is! Map) {
        return RpcResponse(0, 'Unexpected migration status response', null);
      }
      status = Map<String, dynamic>.from(result);
    }
    final decision = pvacKeySwitchDecision(status);
    if (!decision.allowed) {
      // Legacy key/cipher state: honest guided stop, no submission.
      _setPvacKeyState('migration');
      return RpcResponse(0, pvacLegacyMigrationGuidance, null);
    }
    final wide = status['proof_math']?.toString() == 'wide';
    final encData = <String, dynamic>{
      'new_pubkey': localPvacPubkey,
      'aes_kat': aesKatHex,
    };
    if (status['proof_key'] == true) {
      final blindInput = BytesBuilder()
        ..add(utf8.encode('octra:pvac:key_owner'))
        ..addByte(0)
        ..add(utf8.encode(wallet.address));
      final blind = crypto_hash.sha256.convert(blindInput.toBytes()).bytes;
      final rnd = Random.secure();
      final seed = Uint8List.fromList(
          List.generate(32, (_) => rnd.nextInt(256)));
      final material = await _runPvacTask(
        'Preparing key switch',
        () => pvacWorker.keySwitchMaterial(
          privateKeyBase64: wallet.privateKeyBase64,
          seedB64: base64Encode(seed),
          blindB64: base64Encode(blind),
          wide: wide,
        ),
        showProgress: showProgress,
        timeout: const Duration(seconds: 240),
        hint: 'Proving key ownership on this device. '
            'This is a one-time setup — keep the app open.',
      );
      encData['owner_cipher'] = material['owner_cipher'];
      encData['owner_proof'] = material['owner_proof'];
    }
    final feeRaw = await recommendedFeeRaw('key_switch');
    final keyHash = crypto_hash.sha256
        .convert(base64Decode(localPvacPubkey))
        .toString()
        .substring(0, 16);
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": wallet.address,
      "amount": "0",
      "nonce": txNonce,
      "ou": feeRaw,
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": "key_switch",
      "encrypted_data": jsonEncode(encData),
      "message": "encryption key switch | new_key:$keyHash",
    };
    final signed = await _signTxPayload(wallet, payload);
    return rpc.sendTransaction(signed);
  }

  Future<List<String>> _customTokenAddresses(Wallet wallet) async {
    final raw = await _storage.read(key: 'custom_tokens_${wallet.address}');
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((item) => item.toString())
            .where((item) => item.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>?> _loadToken(
      String address, String walletAddress) async {
    try {
      final symbolValue = await rpc.contractStorageRpc(address, 'symbol');
      final symbol = symbolValue?.toString() ?? '';
      if (symbol.isEmpty || symbol == '0' || symbol == 'null') return null;

      final nameValue = await rpc.contractStorageRpc(address, 'name');
      final decimalsValue = await rpc.contractStorageRpc(address, 'decimals');
      final supplyValue = await rpc.contractStorageRpc(address, 'total_supply');
      final balance = await rpc.contractCallViewRpc(
        address,
        'balance_of',
        [walletAddress],
        walletAddress,
      );

      return {
        'address': address,
        'symbol': symbol.length > 10 ? symbol.substring(0, 10) : symbol,
        'name': (nameValue?.toString().isNotEmpty ?? false)
            ? nameValue.toString()
            : symbol,
        'decimals': decimalsValue?.toString() ?? '0',
        'total_supply': supplyValue?.toString() ?? '0',
        'balance': balance?.toString() ?? '0',
      };
    } catch (e) {
      debugPrint("Token load error for $address: $e");
      return null;
    }
  }

  /// Human decimal amount -> raw integer units string.
  ///
  /// Rust core slice 5: Rust primary, Dart fallback, identical
  /// semantics including quirks (non-digits stripped — '1,000.5'
  /// and '1e3' parse — fraction truncated not rounded).
  /// Differential-tested over the quirk table; this feeds every
  /// amount the wallet sends, swaps or bridges.
  String? _parseUnits(String humanAmount, int decimals,
      {bool forceDartFallbackForTest = false}) {
    if (!forceDartFallbackForTest &&
        decimals >= 0 &&
        !humanAmount.contains('\x00')) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        return native.parseUnits(humanAmount, decimals);
      }
      logRustCoreFallbackOnce('amount parsing');
    }
    return _parseUnitsDart(humanAmount, decimals);
  }

  /// Dart implementation of [_parseUnits] — the fallback when the
  /// Rust core cannot load.
  String? _parseUnitsDart(String humanAmount, int decimals) {
    var value = humanAmount.trim();
    if (value.isEmpty || value.startsWith('-')) return null;
    final parts = value.split('.');
    if (parts.length > 2) return null;

    final whole = parts[0].replaceAll(RegExp(r'[^0-9]'), '');
    var fraction =
        parts.length == 2 ? parts[1].replaceAll(RegExp(r'[^0-9]'), '') : '';
    if (whole.isEmpty && fraction.isEmpty) return null;
    if (fraction.length > decimals) {
      fraction = fraction.substring(0, decimals);
    }
    while (fraction.length < decimals) {
      fraction += '0';
    }

    final raw = '${whole.isEmpty ? '0' : whole}$fraction'
        .replaceFirst(RegExp(r'^0+'), '');
    return raw.isEmpty ? '0' : raw;
  }

  Future<void> _fetchEncryptedBalance(Wallet wallet) async {
    if (!_isActiveWallet(wallet)) return;
    encryptedBalance = 0.0;
    encryptedRaw = 0;
    pendingPrivateTransfers = [];

    if (!nativeCore.isAvailable) return;

    try {
      final publicKeyBase64 = await _walletPublicKeyBase64(wallet);
      final signature = await _signMessageBase64(
        wallet,
        "octra_encryptedBalance|${wallet.address}",
      );
      final result = await rpc.getEncryptedBalanceRpc(
        wallet.address,
        signature,
        publicKeyBase64,
      );
      if (!_isActiveWallet(wallet)) return;
      final cipher = result?['cipher']?.toString() ??
          result?['encrypted_balance']?.toString() ??
          '0';
      if (cipher.isEmpty || cipher == '0') return;

      // pvac_ser gate (glue plan item 3): refuse malformed or
      // wrong-profile ciphers before they reach the native
      // stack — the extended core silently mis-decodes legacy
      // ciphers instead of erroring (2026-12-05). Throws into
      // the catch below, keeping the last good balance.
      validatePvacCipherForProfile(cipher, activePvacProfile);

      // Run fheDecrypt directly via nativeCore (not through the serial PVAC
      // worker queue) so it is never blocked behind a queued registerPubkey.
      // fheDecrypt is fast (<500 ms) so a brief main-isolate call is fine.
      final decrypted = await nativeCore.executePrivacyOperation(
        {
          'op': 'fhe_decrypt',
          'private_key_b64': wallet.privateKeyBase64,
          'cipher': cipher,
        },
        profile: activePvacProfile,
      );
      if (decrypted['ok'] != true) {
        throw StateError(
            (decrypted['error'] ?? 'fhe_decrypt failed').toString());
      }
      if (!_isActiveWallet(wallet)) return;
      final raw = int.tryParse(decrypted['amount_raw']?.toString() ?? '0') ?? 0;
      // A genuine balance decodes as a clean i64 (field_hi == 0) far below
      // total supply. A core/profile mismatch does NOT error here — it
      // silently mis-decodes into ~1e18 garbage (reproduced locally:
      // 90.04625 OCT read back as 7.56e12 OCT). Never render that as a
      // balance; fail the refresh and keep the last good value at 0.
      final fieldHi =
          int.tryParse(decrypted['field_hi']?.toString() ?? '0') ?? 0;
      if (raw < 0 || fieldHi != 0 || raw > 100000000000000000) {
        throw StateError(
            'Private balance decode is implausible (key profile mismatch)');
      }
      encryptedRaw = raw;
      encryptedBalance = encryptedRaw / 1000000.0;
    } catch (e) {
      debugPrint("Encrypted balance refresh error: $e");
    }
  }

  Future<String?> _fetchEncryptedCipher(Wallet wallet) async {
    final publicKeyBase64 = await _walletPublicKeyBase64(wallet);
    final signature = await _signMessageBase64(
      wallet,
      "octra_encryptedBalance|${wallet.address}",
    );
    final balance = await rpc.getEncryptedBalanceRpc(
      wallet.address,
      signature,
      publicKeyBase64,
    );
    final cipher = balance?['cipher']?.toString();
    if (cipher != null && cipher.isNotEmpty) {
      // pvac_ser gate: this cipher becomes current_cipher for
      // decrypt/stealth-send proofs; refuse wrong-profile or
      // malformed bytes here with an honest error.
      validatePvacCipherForProfile(cipher, activePvacProfile);
      return cipher;
    }

    final cipherResult = await rpc.getEncryptedCipherRpc(wallet.address);
    final fallbackCipher = cipherResult?['cipher']?.toString();
    if (fallbackCipher != null && fallbackCipher.isNotEmpty) {
      validatePvacCipherForProfile(fallbackCipher, activePvacProfile);
    }
    return fallbackCipher;
  }

  Future<Map<String, dynamic>> _buildSelfPrivacyTx({
    required Wallet wallet,
    required int amountRaw,
    required String opType,
    required String encryptedData,
    required String ou,
  }) async {
    return _buildPrivacyTx(
      wallet: wallet,
      to: wallet.address,
      amountRaw: amountRaw,
      opType: opType,
      encryptedData: encryptedData,
      ou: ou,
    );
  }

  Future<Map<String, dynamic>> _buildPrivacyTx({
    required Wallet wallet,
    required String to,
    required int amountRaw,
    required String opType,
    required String encryptedData,
    required String ou,
  }) async {
    final txNonce = await _nextNonce(wallet);
    final payload = <String, dynamic>{
      "from": wallet.address,
      "to_": to,
      "amount": amountRaw.toString(),
      "nonce": txNonce,
      "ou": ou,
      "timestamp": (DateTime.now().millisecondsSinceEpoch / 1000).toDouble(),
      "op_type": opType,
      "encrypted_data": encryptedData,
    };
    return _signTxPayload(wallet, payload);
  }

  Future<int> _nextNonce(Wallet wallet) async {
    final bn = await rpc.getBalanceAndNonce(wallet.address);
    var currentNonce = int.tryParse(bn['nonce'].toString()) ?? nonce;
    final staging = await rpc.getStaging();
    final staged = staging['staged_transactions'] ?? staging['transactions'];
    if (staged is List) {
      final myStaged =
          staged.where((tx) => tx is Map && tx['from'] == wallet.address);
      if (myStaged.isNotEmpty) {
        final maxStagedNonce = myStaged
            .map((tx) => int.tryParse((tx as Map)['nonce'].toString()) ?? 0)
            .reduce((cur, next) => cur > next ? cur : next);
        if (maxStagedNonce > currentNonce) currentNonce = maxStagedNonce;
      }
    }
    return currentNonce + 1;
  }

  Future<Map<String, dynamic>> _signTxPayload(
    Wallet wallet,
    Map<String, dynamic> payload,
  ) async {
    if (wallet.watchOnly || wallet.privateKeyBase64.isEmpty) {
      throw StateError(
          'This is a watch-only wallet — it holds no keys on this '
          'device and cannot sign. Import the wallet to spend.');
    }
    if (!await _walletMatchesPrivateKey(wallet)) {
      throw StateError(
          'Selected wallet address does not match its private key');
    }
    // Capability-gated signing format: domain-separated bytes
    // when the node reports the opening profile (mainnet today),
    // the historical canonical JSON where it does not (devnet /
    // old nodes). Refuses outright on a profile mismatch.
    final decision = await refreshTxSigningDecision();
    final signature = await _signBytesBase64(
      wallet,
      txBytesToSign(
        decision: decision,
        opType: (payload["op_type"] ?? "standard").toString(),
        canonicalJson: _canonicalTxJson(payload),
      ),
    );
    final publicKeyBase64 = await _walletPublicKeyBase64(wallet);
    final signed = Map<String, dynamic>.from(payload);
    signed["signature"] = signature;
    signed["public_key"] = publicKeyBase64;
    return signed;
  }

  String _canonicalTxJson(Map<String, dynamic> tx) {
    final buffer = StringBuffer();
    buffer.write('{"from":${jsonEncode(tx["from"])}');
    buffer.write(',"to_":${jsonEncode(tx["to_"])}');
    buffer.write(',"amount":${jsonEncode(tx["amount"].toString())}');
    buffer.write(',"nonce":${tx["nonce"]}');
    buffer.write(',"ou":${jsonEncode(tx["ou"].toString())}');
    buffer.write(',"timestamp":${jsonEncode(tx["timestamp"])}');
    buffer.write(
        ',"op_type":${jsonEncode((tx["op_type"] ?? "standard").toString())}');
    final encryptedData = tx["encrypted_data"]?.toString() ?? '';
    if (encryptedData.isNotEmpty) {
      buffer.write(',"encrypted_data":${jsonEncode(encryptedData)}');
    }
    final message = tx["message"]?.toString() ?? '';
    if (message.isNotEmpty) {
      buffer.write(',"message":${jsonEncode(message)}');
    }
    buffer.write('}');
    return buffer.toString();
  }

  Future<String> _walletPublicKeyBase64(Wallet wallet) async {
    final privKeyBytes = base64Decode(wallet.privateKeyBase64);
    return base64Encode(await ed25519PublicKey(privKeyBytes));
  }

  /// Signs a non-transaction message (encrypted-balance request,
  /// circle read auth, PVAC registration, relay subject). Upstream
  /// does not domain-separate these; only transaction signatures
  /// carry the signing domain (see lib/tx_signing.dart).
  Future<String> _signMessageBase64(Wallet wallet, String message) =>
      _signBytesBase64(wallet, utf8.encode(message));

  Future<String> _signBytesBase64(Wallet wallet, List<int> bytes) async {
    final privKeyBytes = base64Decode(wallet.privateKeyBase64);
    return base64Encode(await ed25519Sign(privKeyBytes, bytes));
  }

  // ── Portfolio ────────────────────────────────────────────────────────────

  void invalidatePriceCache() => _priceFetchedAt = null;

  Future<void> fetchPriceData() async {
    if (isPriceFetching) return;
    if (_priceFetchedAt != null &&
        DateTime.now().difference(_priceFetchedAt!) <
            const Duration(minutes: 5)) {
      return;
    }

    isPriceFetching = true;
    notifyListeners();

    try {
      final client = http.Client();
      try {
        final priceRes = await client
            .get(Uri.parse(
              'https://api.coingecko.com/api/v3/simple/price'
              '?ids=octra&vs_currencies=usd&include_24hr_change=true',
            ))
            .timeout(const Duration(seconds: 10));

        if (priceRes.statusCode == 200) {
          final data = jsonDecode(priceRes.body) as Map?;
          final octraData = data?['octra'] as Map?;
          if (octraData != null) {
            octPrice = (octraData['usd'] as num?)?.toDouble() ?? octPrice;
            priceChange24h =
                (octraData['usd_24h_change'] as num?)?.toDouble() ??
                    priceChange24h;
          }
        }

        final chartRes = await client
            .get(Uri.parse(
              'https://api.coingecko.com/api/v3/coins/octra/market_chart'
              '?vs_currency=usd&days=7',
            ))
            .timeout(const Duration(seconds: 10));

        if (chartRes.statusCode == 200) {
          final data = jsonDecode(chartRes.body) as Map?;
          final prices = data?['prices'] as List?;
          if (prices != null && prices.isNotEmpty) {
            priceHistory = prices.map<List<double>>((p) {
              final pair = p as List;
              return [(pair[0] as num).toDouble(), (pair[1] as num).toDouble()];
            }).toList();
          }
        }

        _priceFetchedAt = DateTime.now();
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('Price fetch error: $e');
    }

    isPriceFetching = false;
    notifyListeners();
  }

  Future<void> fetchAllWalletBalances() async {
    if (wallets.isEmpty) return;
    try {
      final results = await Future.wait(
        wallets.map((w) => rpc.getBalanceAndNonce(w.address)),
      );
      for (var i = 0; i < wallets.length; i++) {
        final bal = results[i]['balance'];
        if (bal is double) walletPublicBalances[wallets[i].address] = bal;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('fetchAllWalletBalances error: $e');
    }
  }

  double get totalPortfolioOct {
    if (walletPublicBalances.isEmpty) return publicBalance;
    var total = 0.0;
    for (final w in wallets) {
      total += walletPublicBalances[w.address] ?? 0.0;
    }
    return total;
  }

  double get totalPortfolioUsd => totalPortfolioOct * octPrice;
}

Future<Map<String, String>?> _processInputWorker(String input) async {
  try {
    final normalized = input.trim().replaceAll(RegExp(r'\s+'), ' ');
    final wordCount = normalized.isEmpty ? 0 : normalized.split(' ').length;
    Uint8List privateKeyBytes;
    String? mnemonic;

    if (wordCount >= 12) {
      mnemonic = normalized.toLowerCase();
      if (!bip39.validateMnemonic(mnemonic)) return null;
      final seed = bip39.mnemonicToSeed(mnemonic);
      privateKeyBytes =
          await crypto_utils.deriveForNetwork(Uint8List.fromList(seed));
    } else {
      final clean = normalized.trim();
      if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(clean)) {
        final bytes = <int>[];
        for (var i = 0; i < clean.length; i += 2) {
          bytes.add(int.parse(clean.substring(i, i + 2), radix: 16));
        }
        privateKeyBytes = Uint8List.fromList(bytes);
      } else {
        privateKeyBytes = base64Decode(clean);
      }
    }

    if (privateKeyBytes.length != 32) return null;

    final pubKey = await ed25519PublicKey(privateKeyBytes);
    final addr = await octraAddressFromPubKey(pubKey);

    return {
      'address': addr,
      'privateKeyBase64': base64Encode(privateKeyBytes),
      'mnemonic': mnemonic ?? '',
    };
  } catch (_) {
    return null;
  }
}

Future<Map<String, String>> _deriveAccountWorker(
    Map<String, dynamic> args) async {
  final mnemonic = args['mnemonic'] as String;
  final account = (args['account'] as num).toInt();
  final seed = bip39.mnemonicToSeed(mnemonic);
  final privateKeyBytes = await crypto_utils.deriveForNetwork(
    Uint8List.fromList(seed),
    account: account,
  );

  final pubKey = await ed25519PublicKey(privateKeyBytes);
  final addr = await octraAddressFromPubKey(pubKey);

  return {
    'mnemonic': mnemonic,
    'address': addr,
    'privateKeyBase64': base64Encode(privateKeyBytes),
  };
}

Future<Map<String, String>> _generateWalletWorker(dynamic _) async {
  final mnemonic = bip39.generateMnemonic();
  final seed = bip39.mnemonicToSeed(mnemonic);
  final privateKeyBytes =
      await crypto_utils.deriveForNetwork(Uint8List.fromList(seed));

  final pubKey = await ed25519PublicKey(privateKeyBytes);
  final addr = await octraAddressFromPubKey(pubKey);

  return {
    'mnemonic': mnemonic,
    'address': addr,
    'privateKeyBase64': base64Encode(privateKeyBytes),
  };
}
