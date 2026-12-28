import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Wire format for an end-to-end encrypted cloud sync document.
const String cloudEncryptedFormat = 'dayspark.cloud.enc.v1';

const int cloudEncryptedVersion = 1;
const String _kdfPbkdf2Sha256 = 'pbkdf2-hmac-sha256';
const String _kdfNone = 'none';
const String _cipherAes256Gcm = 'aes-256-gcm';
const int _keyBytes = 32;
const int _saltBytes = 16;
const int _ivBytes = 12;
const int _tagBits = 128;
const int _maxIterations = 2000000;

/// Raised when an encrypted remote document cannot be unlocked (missing
/// passphrase, wrong passphrase/key, unsupported envelope version, or tampered
/// ciphertext/metadata). Callers must never overwrite the remote document
/// after this error.
class CloudDecryptionException implements Exception {
  const CloudDecryptionException(this.message);

  final String message;

  @override
  String toString() => 'CloudDecryptionException: $message';
}

/// Encrypts and decrypts the cloud sync document payload using AES-256-GCM
/// from `pointycastle`.
///
/// Keys never leave the device and are never serialized into the envelope or
/// included in logs / exception messages. Envelope metadata (format, version,
/// kdf, iterations, salt, cipher, iv) is authenticated as GCM AAD so tampering
/// or downgrade attempts fail decryption.
class CloudStateCipher {
  CloudStateCipher._({
    required Uint8List? rawKey,
    required String? passphrase,
    required int iterations,
    Random? random,
  }) : _rawKey = rawKey == null ? null : Uint8List.fromList(rawKey),
       _passphrase = passphrase,
       _iterations = iterations,
       _random = random ?? Random.secure();

  /// Derives a 256-bit key from [passphrase] via PBKDF2-HMAC-SHA256 using a
  /// fresh random 16-byte salt on each encrypt.
  factory CloudStateCipher.fromPassphrase(
    String passphrase, {
    int iterations = defaultIterations,
    Random? random,
  }) {
    if (passphrase.isEmpty) {
      throw ArgumentError.value(passphrase, 'passphrase', 'must not be empty');
    }
    if (iterations < 1 || iterations > _maxIterations) {
      throw RangeError.range(iterations, 1, _maxIterations, 'iterations');
    }
    return CloudStateCipher._(
      rawKey: null,
      passphrase: passphrase,
      iterations: iterations,
      random: random,
    );
  }

  /// Uses a caller-provided 32-byte encryption key directly (no KDF).
  factory CloudStateCipher.fromRawKey(Uint8List key, {Random? random}) {
    if (key.length != _keyBytes) {
      throw ArgumentError.value(
        key.length,
        'key',
        'must be exactly $_keyBytes bytes',
      );
    }
    return CloudStateCipher._(
      rawKey: key,
      passphrase: null,
      iterations: 0,
      random: random,
    );
  }

  /// Interprets a user-supplied secret string:
  /// - `base64:<44 chars>` decoding to 32 bytes → raw key mode
  /// - `hex:<64 hex chars>` decoding to 32 bytes → raw key mode
  /// - anything else → passphrase mode with PBKDF2-HMAC-SHA256
  factory CloudStateCipher.fromUserSecret(
    String secret, {
    int iterations = defaultIterations,
    Random? random,
  }) {
    final raw = tryParseRawKey(secret);
    if (raw != null) {
      return CloudStateCipher.fromRawKey(raw, random: random);
    }
    return CloudStateCipher.fromPassphrase(
      secret,
      iterations: iterations,
      random: random,
    );
  }

  /// Default PBKDF2-HMAC-SHA256 iteration count. High enough for real-world
  /// brute-force resistance while staying responsive in pure-Dart runtimes.
  static const int defaultIterations = 120000;

  final Uint8List? _rawKey;
  final String? _passphrase;
  final int _iterations;
  final Random _random;

  bool get usesRawKey => _rawKey != null;

  /// Parses an explicit `base64:` or `hex:` encoded 32-byte key.
  /// Returns null when [input] should be treated as a passphrase instead.
  static Uint8List? tryParseRawKey(String input) {
    final trimmed = input.trim();
    if (trimmed.startsWith('base64:')) {
      try {
        final decoded = base64Decode(trimmed.substring('base64:'.length).trim());
        if (decoded.length == _keyBytes) return Uint8List.fromList(decoded);
      } on FormatException {
        return null;
      }
      return null;
    }
    if (trimmed.startsWith('hex:')) {
      final hex = trimmed.substring('hex:'.length).trim();
      if (hex.length != _keyBytes * 2 ||
          !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
        return null;
      }
      final out = Uint8List(_keyBytes);
      for (var i = 0; i < _keyBytes; i++) {
        out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      return out;
    }
    return null;
  }

  /// Fast check for whether [body] is a `dayspark.cloud.enc.v1` envelope.
  static bool isEncryptedDocument(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map && decoded['format'] == cloudEncryptedFormat;
    } on FormatException {
      return false;
    }
  }

  String encrypt(String plaintext) {
    final iv = _randomBytes(_ivBytes);
    final Uint8List salt;
    final String kdf;
    final int iterations;
    final Uint8List key;

    if (_rawKey != null) {
      salt = Uint8List(0);
      kdf = _kdfNone;
      iterations = 0;
      key = _rawKey;
    } else {
      salt = _randomBytes(_saltBytes);
      kdf = _kdfPbkdf2Sha256;
      iterations = _iterations;
      key = _deriveKey(_passphrase!, salt, iterations);
    }

    final saltB64 = base64Encode(salt);
    final ivB64 = base64Encode(iv);
    final aad = _buildAad(
      version: cloudEncryptedVersion,
      kdf: kdf,
      iterations: iterations,
      saltB64: saltB64,
      cipher: _cipherAes256Gcm,
      ivB64: ivB64,
    );

    final gcm = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), _tagBits, iv, aad));
    final inputBytes = Uint8List.fromList(utf8.encode(plaintext));
    final encrypted = gcm.process(inputBytes);

    return jsonEncode(<String, dynamic>{
      'format': cloudEncryptedFormat,
      'version': cloudEncryptedVersion,
      'kdf': kdf,
      'iterations': iterations,
      'salt': saltB64,
      'cipher': _cipherAes256Gcm,
      'iv': ivB64,
      'ciphertext': base64Encode(encrypted),
    });
  }

  String decrypt(String envelopeJson) {
    final Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(envelopeJson);
      if (decoded is! Map<String, dynamic>) {
        throw const CloudDecryptionException('Encrypted document is malformed.');
      }
      envelope = decoded;
    } on FormatException {
      throw const CloudDecryptionException('Encrypted document is not valid JSON.');
    }

    if (envelope['format'] != cloudEncryptedFormat) {
      throw const CloudDecryptionException('Unsupported encrypted document format.');
    }
    final version = envelope['version'];
    if (version != cloudEncryptedVersion) {
      throw CloudDecryptionException(
        'Unsupported encryption version: $version.',
      );
    }
    final cipher = envelope['cipher'];
    if (cipher != _cipherAes256Gcm) {
      throw CloudDecryptionException('Unsupported cipher: $cipher.');
    }

    final kdf = envelope['kdf'];
    final iterations = envelope['iterations'];
    final saltB64 = envelope['salt'];
    final ivB64 = envelope['iv'];
    final ciphertextB64 = envelope['ciphertext'];
    if (kdf is! String ||
        iterations is! int ||
        saltB64 is! String ||
        ivB64 is! String ||
        ciphertextB64 is! String) {
      throw const CloudDecryptionException(
        'Encrypted document is missing required metadata.',
      );
    }

    final Uint8List salt;
    final Uint8List iv;
    final Uint8List ciphertext;
    try {
      salt = base64Decode(saltB64);
      iv = base64Decode(ivB64);
      ciphertext = base64Decode(ciphertextB64);
    } on FormatException {
      throw const CloudDecryptionException(
        'Encrypted document contains invalid base64 data.',
      );
    }
    if (iv.length != _ivBytes) {
      throw const CloudDecryptionException('Encrypted document has invalid IV.');
    }

    final Uint8List key;
    if (kdf == _kdfNone) {
      if (_rawKey == null) {
        throw const CloudDecryptionException(
          'Remote document requires a 32-byte encryption key.',
        );
      }
      key = _rawKey;
    } else if (kdf == _kdfPbkdf2Sha256) {
      if (_passphrase == null) {
        throw const CloudDecryptionException(
          'Remote document requires a sync passphrase.',
        );
      }
      if (salt.length < _saltBytes) {
        throw const CloudDecryptionException(
          'Encrypted document has invalid KDF salt.',
        );
      }
      if (iterations < 1 || iterations > _maxIterations) {
        throw const CloudDecryptionException(
          'Encrypted document has unsupported KDF iterations.',
        );
      }
      key = _deriveKey(_passphrase, salt, iterations);
    } else {
      throw CloudDecryptionException('Unsupported KDF: $kdf.');
    }

    final aad = _buildAad(
      version: version as int,
      kdf: kdf,
      iterations: iterations,
      saltB64: saltB64,
      cipher: cipher as String,
      ivB64: ivB64,
    );

    final gcm = GCMBlockCipher(AESEngine())
      ..init(false, AEADParameters(KeyParameter(key), _tagBits, iv, aad));
    try {
      final plaintext = gcm.process(ciphertext);
      return utf8.decode(plaintext);
    } on InvalidCipherTextException {
      throw const CloudDecryptionException(
        'Failed to decrypt remote document. Check your passphrase or key.',
      );
    } on FormatException {
      throw const CloudDecryptionException(
        'Decrypted payload is not valid UTF-8.',
      );
    }
  }

  Uint8List _deriveKey(String passphrase, Uint8List salt, int iterations) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, _keyBytes));
    return derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
  }

  Uint8List _randomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }

  static Uint8List _buildAad({
    required int version,
    required String kdf,
    required int iterations,
    required String saltB64,
    required String cipher,
    required String ivB64,
  }) => Uint8List.fromList(
    utf8.encode(
      '$cloudEncryptedFormat|$version|$kdf|$iterations|$saltB64|$cipher|$ivB64',
    ),
  );

  @override
  String toString() =>
      usesRawKey ? 'CloudStateCipher(rawKey)' : 'CloudStateCipher(pbkdf2)';
}
