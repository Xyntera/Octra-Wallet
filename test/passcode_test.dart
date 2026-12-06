import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/wallet.dart';

void main() {
  group('passcodeError (upstream rules)', () {
    test('rejects under 8 chars', () {
      expect(WalletController.passcodeError('Ab1!xyz'), isNotNull);
    });
    test('rejects short without the letter+digit+symbol mix', () {
      expect(WalletController.passcodeError('abcdefgh'), isNotNull);
      expect(WalletController.passcodeError('abcd1234'), isNotNull);
      expect(WalletController.passcodeError(r'1234!@#$'), isNotNull);
    });
    test('accepts a short mixed passcode', () {
      expect(WalletController.passcodeError('Abcd123!'), isNull);
    });
    test('accepts 15+ chars without symbols', () {
      expect(WalletController.passcodeError('correct horse battery'), isNull);
      expect(WalletController.passcodeError('123456789012345'), isNull);
    });
    test('rejects over 64 chars', () {
      expect(WalletController.passcodeError('a' * 65), isNotNull);
    });
  });
}
