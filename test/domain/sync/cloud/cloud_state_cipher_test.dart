import 'dart:convert';
import 'dart:typed_data';

import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sample = '{"format":"dayspark.cloud.v1","seq":1,"records":{"a":"灵光"}}';

  test('passphrase round-trips with default PBKDF2-HMAC-SHA256 iterations', () {
    final cipher = CloudStateCipher.fromPassphrase('correct-horse-battery');
    final encrypted = cipher.encrypt(sample);

    expect(CloudStateCipher.isEncryptedDocument(encrypted), isTrue);
    expect(encrypted, isNot(contains('灵光')));
    expect(encrypted, isNot(contains('correct-horse-battery')));

    final envelope = jsonDecode(encrypted) as Map<String, dynamic>;
    expect(envelope['format'], cloudEncryptedFormat);
    expect(envelope['version'], cloudEncryptedVersion);
    expect(envelope['kdf'], 'pbkdf2-hmac-sha256');
    expect(envelope['iterations'], CloudStateCipher.defaultIterations);
    expect(envelope['cipher'], 'aes-256-gcm');
    expect(base64Decode(envelope['salt'] as String).length, 16);
    expect(base64Decode(envelope['iv'] as String).length, 12);

    expect(cipher.decrypt(encrypted), sample);
    expect(cipher.toString(), isNot(contains('correct-horse-battery')));
  });

  test('each encrypt uses a fresh salt and IV', () {
    final cipher = CloudStateCipher.fromPassphrase('pw', iterations: 1000);
    final a = jsonDecode(cipher.encrypt(sample)) as Map<String, dynamic>;
    final b = jsonDecode(cipher.encrypt(sample)) as Map<String, dynamic>;
    expect(a['salt'], isNot(equals(b['salt'])));
    expect(a['iv'], isNot(equals(b['iv'])));
    expect(a['ciphertext'], isNot(equals(b['ciphertext'])));
  });

  test('raw 32-byte keys round-trip via constructor, hex: and base64:', () {
    final key = Uint8List.fromList(List.generate(32, (i) => i + 1));
    final hexKey =
        'hex:${key.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    final b64Key = 'base64:${base64Encode(key)}';

    final c1 = CloudStateCipher.fromRawKey(key);
    final c2 = CloudStateCipher.fromUserSecret(hexKey);
    final c3 = CloudStateCipher.fromUserSecret(b64Key);

    expect(c1.usesRawKey, isTrue);
    expect(c2.usesRawKey, isTrue);
    expect(c3.usesRawKey, isTrue);

    final encrypted = c1.encrypt(sample);
    final envelope = jsonDecode(encrypted) as Map<String, dynamic>;
    expect(envelope['kdf'], 'none');
    expect(c2.decrypt(encrypted), sample);
    expect(c3.decrypt(encrypted), sample);
  });

  test('wrong passphrase is rejected with CloudDecryptionException', () {
    final writer = CloudStateCipher.fromPassphrase('right-pass', iterations: 1000);
    final reader = CloudStateCipher.fromPassphrase('wrong-pass', iterations: 1000);
    final encrypted = writer.encrypt(sample);

    expect(
      () => reader.decrypt(encrypted),
      throwsA(
        isA<CloudDecryptionException>().having(
          (e) => e.message,
          'message',
          allOf(isNot(contains('right-pass')), isNot(contains('wrong-pass'))),
        ),
      ),
    );
  });

  test('tampered ciphertext or AAD metadata fails authentication', () {
    final cipher = CloudStateCipher.fromPassphrase('secret', iterations: 1000);
    final envelope =
        jsonDecode(cipher.encrypt(sample)) as Map<String, dynamic>;

    final tamperedCipher = Map<String, dynamic>.from(envelope);
    final bytes = base64Decode(tamperedCipher['ciphertext'] as String);
    bytes[0] ^= 0x01;
    tamperedCipher['ciphertext'] = base64Encode(bytes);
    expect(
      () => cipher.decrypt(jsonEncode(tamperedCipher)),
      throwsA(isA<CloudDecryptionException>()),
    );

    final tamperedIterations = Map<String, dynamic>.from(envelope)
      ..['iterations'] = 1001;
    expect(
      () => cipher.decrypt(jsonEncode(tamperedIterations)),
      throwsA(isA<CloudDecryptionException>()),
    );
  });

  test('unsupported version or wrong key mode is rejected', () {
    final cipher = CloudStateCipher.fromPassphrase('secret', iterations: 1000);
    final envelope =
        jsonDecode(cipher.encrypt(sample)) as Map<String, dynamic>;
    envelope['version'] = 99;
    expect(
      () => cipher.decrypt(jsonEncode(envelope)),
      throwsA(isA<CloudDecryptionException>()),
    );

    final raw = CloudStateCipher.fromRawKey(Uint8List(32));
    expect(
      () => raw.decrypt(cipher.encrypt(sample)),
      throwsA(isA<CloudDecryptionException>()),
    );
  });

  test('invalid raw key length throws ArgumentError', () {
    expect(
      () => CloudStateCipher.fromRawKey(Uint8List(16)),
      throwsArgumentError,
    );
  });
}
