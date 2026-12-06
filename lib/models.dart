class Wallet {
  final String address;
  final String privateKeyBase64;
  final String? mnemonic;
  final String name;
  final int color;

  /// HD derivation account index (see utils/derivation.dart deriveForNetwork).
  /// 0 is the primary account created/imported from the seed phrase; accounts
  /// added through "Add derived account" use 1, 2, ... Wallets stored before
  /// v1.3.0 have no index and default to 0.
  final int accountIndex;

  /// Watch-only wallets hold an address and no keys: balances and
  /// history work, signing is refused everywhere.
  final bool watchOnly;

  Wallet({
    required this.address,
    required this.privateKeyBase64,
    this.mnemonic,
    String? name,
    int? color,
    this.accountIndex = 0,
    this.watchOnly = false,
  }) :
    name = name ?? "Wallet",
    color = color ?? 0xFF357AF6; // System Blue default

  Map<String, dynamic> toJson() => {
    'address': address,
    'privateKeyBase64': privateKeyBase64,
    'mnemonic': mnemonic,
    'name': name,
    'color': color,
    'accountIndex': accountIndex,
    'watchOnly': watchOnly,
  };

  factory Wallet.fromJson(Map<String, dynamic> json) {
    return Wallet(
      address: json['address'],
      privateKeyBase64: json['privateKeyBase64'],
      mnemonic: json['mnemonic'],
      name: json['name'],
      color: json['color'],
      accountIndex: (json['accountIndex'] as num?)?.toInt() ?? 0,
      watchOnly: json['watchOnly'] == true,
    );
  }
}
