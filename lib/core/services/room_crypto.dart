import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

/// Client-side AES-256-GCM E2EE helper for Shared Listening rooms.
/// Public MQTT-over-WSS brokers never see plaintext room codes or payloads.
class RoomCrypto {
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const String _keySalt = 'chepuh-music-room-aes-v1:';
  static const String _topicSalt = 'chepuh-music-room-topic-v1:';

  static final AesGcm _cipher = AesGcm.with256bits();

  /// Generates a 6-character unambiguous uppercase room code (no `0/O/1/I`).
  static String generateRoomCode({int length = 6, Random? random}) {
    final rng = random ?? Random.secure();
    return List.generate(
      length,
      (_) => _alphabet[rng.nextInt(_alphabet.length)],
    ).join();
  }

  /// Normalizes user-entered room codes (uppercase, stripped whitespace/dashes).
  static String normalizeCode(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '').trim();

  /// Returns an opaque MQTT topic derived from SHA-256 so brokers cannot read
  /// the human room code.
  static String topicForCode(String roomCode) {
    final norm = normalizeCode(roomCode);
    final digest = crypto.sha256.convert(utf8.encode('$_topicSalt$norm'));
    return 'chepuh/r/${digest.toString().substring(0, 24)}';
  }

  /// Derives a 256-bit AES key from [roomCode].
  static SecretKey deriveKey(String roomCode) {
    final norm = normalizeCode(roomCode);
    final digest = crypto.sha256.convert(utf8.encode('$_keySalt$norm'));
    return SecretKey(digest.bytes);
  }

  /// Encrypts [payload] JSON into base64(`[12-byte nonce | ciphertext | 16-byte MAC]`).
  static Future<String> encryptJson(
    Map<String, dynamic> payload,
    SecretKey key,
  ) async {
    final plain = utf8.encode(jsonEncode(payload));
    final nonce = _cipher.newNonce();
    final box = await _cipher.encrypt(plain, secretKey: key, nonce: nonce);
    final combined = <int>[
      ...box.nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ];
    return base64Encode(combined);
  }

  /// Decrypts a base64 frame produced by [encryptJson]. Returns `null` on any
  /// wrong key, corruption, or tampering.
  static Future<Map<String, dynamic>?> decryptJson(
    String encoded,
    SecretKey key,
  ) async {
    try {
      final raw = base64Decode(encoded);
      if (raw.length < 12 + 16) return null;
      final nonce = raw.sublist(0, 12);
      final macBytes = raw.sublist(raw.length - 16);
      final cipherText = raw.sublist(12, raw.length - 16);
      final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
      final clear = await _cipher.decrypt(box, secretKey: key);
      final decoded = jsonDecode(utf8.decode(clear));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
