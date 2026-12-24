import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Salted PIN hashing (PBKDF2-HMAC-SHA256). PIN plaintext is never stored.
///
/// Encoded format: `pbkdf2-sha256$<iterations>$<base64 salt>$<base64 hash>`.

const int kPinMinLength = 4;
const int kPinMaxLength = 8;
const int kPinDefaultIterations = 60000;
const int kPinSaltLength = 16;
const int kPinHashLength = 32;
const String kPinHashScheme = 'pbkdf2-sha256';

final RegExp _pinPattern = RegExp(
  '^[0-9]{$kPinMinLength,$kPinMaxLength}\$',
);

/// A PIN is 4–8 ASCII digits.
bool isValidPin(String pin) => _pinPattern.hasMatch(pin);

/// 16 cryptographically random bytes for a new PIN hash.
Uint8List generatePinSalt() {
  final random = Random.secure();
  final salt = Uint8List(kPinSaltLength);
  for (var i = 0; i < salt.length; i++) {
    salt[i] = random.nextInt(256);
  }
  return salt;
}

/// Hashes [pin] with a fresh salt unless [salt] is supplied (tests).
///
/// Throws [ArgumentError] when [pin] is not 4–8 digits or [iterations] <= 0.
String hashPin(
  String pin, {
  Uint8List? salt,
  int iterations = kPinDefaultIterations,
}) {
  if (!isValidPin(pin)) {
    throw ArgumentError.value(pin, 'pin', 'PIN must be 4-8 digits');
  }
  if (iterations <= 0) {
    throw ArgumentError.value(iterations, 'iterations', 'must be positive');
  }
  final actualSalt = salt ?? generatePinSalt();
  final derived = _pbkdf2(
    utf8.encode(pin),
    actualSalt,
    iterations,
    length: kPinHashLength,
  );
  return '$kPinHashScheme\$$iterations\$${base64Encode(actualSalt)}\$${base64Encode(derived)}';
}

/// Verifies [pin] against an encoded hash. Malformed or empty input is false.
bool verifyPin(String pin, String stored) {
  if (!isValidPin(pin)) return false;
  final parts = stored.split(r'$');
  if (parts.length != 4 || parts[0] != kPinHashScheme) return false;
  final iterations = int.tryParse(parts[1]);
  if (iterations == null || iterations <= 0 || iterations > 10000000) {
    return false;
  }
  final salt = _decodeBase64(parts[2]);
  final expected = _decodeBase64(parts[3]);
  if (salt == null || expected == null) return false;
  if (salt.isEmpty || expected.isEmpty) return false;
  final actual = _pbkdf2(
    utf8.encode(pin),
    salt,
    iterations,
    length: expected.length,
  );
  return _constantTimeEquals(actual, expected);
}

Uint8List? _decodeBase64(String input) {
  try {
    return base64Decode(input);
  } on FormatException {
    return null;
  }
}

Uint8List _pbkdf2(
  List<int> password,
  List<int> salt,
  int iterations, {
  required int length,
}) {
  final hmac = Hmac(sha256, password);
  final blockCount = (length + 31) ~/ 32;
  final out = BytesBuilder(copy: false);
  for (var block = 1; block <= blockCount; block++) {
    final blockSalt = Uint8List(salt.length + 4);
    blockSalt.setRange(0, salt.length, salt);
    blockSalt[salt.length] = (block >> 24) & 0xff;
    blockSalt[salt.length + 1] = (block >> 16) & 0xff;
    blockSalt[salt.length + 2] = (block >> 8) & 0xff;
    blockSalt[salt.length + 3] = block & 0xff;
    var u = Uint8List.fromList(hmac.convert(blockSalt).bytes);
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = Uint8List.fromList(hmac.convert(u).bytes);
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    out.add(t);
  }
  final result = out.toBytes();
  if (result.length == length) return result;
  return Uint8List.sublistView(result, 0, length);
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
