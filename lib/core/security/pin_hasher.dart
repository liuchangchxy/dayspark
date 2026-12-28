import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/key_derivators/api.dart' show Pbkdf2Parameters;
import 'package:pointycastle/key_derivators/pbkdf2.dart';
import 'package:pointycastle/macs/hmac.dart';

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
  final derived = pbkdf2Sha256(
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
  final actual = pbkdf2Sha256(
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

/// Derives a [length]-byte key using PBKDF2-HMAC-SHA256 via `pointycastle`.
Uint8List pbkdf2Sha256(
  List<int> password,
  List<int> salt,
  int iterations, {
  required int length,
}) {
  final derivator = PBKDF2KeyDerivator(HMac.withDigest(SHA256Digest()))
    ..init(
      Pbkdf2Parameters(
        Uint8List.fromList(salt),
        iterations,
        length,
      ),
    );
  return derivator.process(Uint8List.fromList(password));
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
