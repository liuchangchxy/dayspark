import 'dart:convert';
import 'dart:typed_data';

import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isValidPin', () {
    test('accepts 4-8 digits and rejects invalid formats', () {
      expect(isValidPin('1234'), isTrue);
      expect(isValidPin('00000000'), isTrue);
      expect(isValidPin('123'), isFalse);
      expect(isValidPin('123456789'), isFalse);
      expect(isValidPin('12a4'), isFalse);
      expect(isValidPin(''), isFalse);
      expect(isValidPin(' 1234'), isFalse);
      expect(isValidPin('１２３４'), isFalse);
    });
  });

  group('hashPin / verifyPin', () {
    final salt = Uint8List.fromList(List<int>.generate(16, (i) => i));

    test('encodes PBKDF2 hash with salt and never exposes plaintext', () {
      final encoded = hashPin('123456', salt: salt, iterations: 100);
      final parts = encoded.split(r'$');
      expect(parts, hasLength(4));
      expect(parts[0], kPinHashScheme);
      expect(parts[1], '100');
      expect(base64Decode(parts[2]), salt);
      expect(base64Decode(parts[3]), hasLength(kPinHashLength));
      expect(encoded.contains('123456'), isFalse);
      expect(verifyPin('123456', encoded), isTrue);
      expect(verifyPin('654321', encoded), isFalse);
    });

    test('same PIN with different salts produces different hashes', () {
      final a = hashPin('1234', iterations: 50);
      final b = hashPin('1234', iterations: 50);
      expect(a, isNot(b));
      expect(verifyPin('1234', a), isTrue);
      expect(verifyPin('1234', b), isTrue);
    });

    test('same salt and iterations are deterministic', () {
      final a = hashPin('2468', salt: salt, iterations: 50);
      final b = hashPin('2468', salt: salt, iterations: 50);
      expect(a, b);
    });

    test('default hash uses the production iteration count', () {
      final encoded = hashPin('2468');
      expect(encoded.split(r'$')[1], '$kPinDefaultIterations');
      expect(verifyPin('2468', encoded), isTrue);
    });

    test('rejects malformed or tampered hashes', () {
      final valid = hashPin('1234', salt: salt, iterations: 20);
      final parts = valid.split(r'$');
      final tampered = [
        '',
        'plaintext',
        '${parts[0]}\$20\$${parts[2]}',
        '${parts[0]}\$20\$${parts[2]}\$${parts[3]}\$extra',
        'sha1\$20\$${parts[2]}\$${parts[3]}',
        '${parts[0]}\$0\$${parts[2]}\$${parts[3]}',
        '${parts[0]}\$-1\$${parts[2]}\$${parts[3]}',
        '${parts[0]}\$soon\$${parts[2]}\$${parts[3]}',
        '${parts[0]}\$20\$not-base64\$${parts[3]}',
        '${parts[0]}\$20\$${parts[2]}\$not-base64',
        '${parts[0]}\$20\$\$${parts[3]}',
        '${parts[0]}\$20\$${parts[2]}\$',
        '${parts[0]}\$99999999\$${parts[2]}\$${parts[3]}',
      ];
      for (final candidate in tampered) {
        expect(verifyPin('1234', candidate), isFalse, reason: candidate);
      }
      // A flipped byte in the derived key must fail verification.
      final hashBytes = base64Decode(parts[3]);
      hashBytes[0] = hashBytes[0] ^ 0x01;
      final flipped = '${parts[0]}\$${parts[1]}\$${parts[2]}\$${base64Encode(hashBytes)}';
      expect(verifyPin('1234', flipped), isFalse);
      // An invalid PIN is rejected before hashing.
      expect(verifyPin('12', valid), isFalse);
    });

    test('refuses to hash invalid PIN or iterations', () {
      expect(() => hashPin('12'), throwsArgumentError);
      expect(() => hashPin('1234', iterations: 0), throwsArgumentError);
      expect(() => hashPin('1234', iterations: -5), throwsArgumentError);
    });
  });
}
