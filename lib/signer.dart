import 'dart:typed_data';

import 'utils/ed25519.dart';

Future<Uint8List> signTx(
  Uint8List privateKey,
  Uint8List message,
) =>
    ed25519Sign(privateKey, message);
