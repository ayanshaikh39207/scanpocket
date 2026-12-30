import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

/// Handles optional PIN (salted SHA-256 in platform secure storage) and biometric unlock.
class SecurityService {
  SecurityService({
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
  })  : _storage = secureStorage ?? const FlutterSecureStorage(),
        _auth = localAuth ?? LocalAuthentication();

  static const String _pinHashKey = 'scanpocket_pin_hash_v1';
  static const String _pinSaltKey = 'scanpocket_pin_salt_v1';

  final FlutterSecureStorage _storage;
  final LocalAuthentication _auth;

  /// Pure helper usable in unit tests without platform channels.
  static String hashPin(String pin, String salt) {
    final bytes = utf8.encode('$salt::$pin::scanpocket_v1');
    return sha256.convert(bytes).toString();
  }

  static String generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Future<bool> hasPinConfigured() async {
    try {
      final hash = await _storage.read(key: _pinHashKey);
      return hash != null && hash.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPin(String pin) async {
    final salt = generateSalt();
    final hash = hashPin(pin, salt);
    await _storage.write(key: _pinSaltKey, value: salt);
    await _storage.write(key: _pinHashKey, value: hash);
  }

  Future<bool> verifyPin(String pin) async {
    try {
      final salt = await _storage.read(key: _pinSaltKey);
      final stored = await _storage.read(key: _pinHashKey);
      if (salt == null || stored == null) return false;
      final candidate = hashPin(pin, salt);
      return _constantTimeEquals(candidate, stored);
    } catch (_) {
      return false;
    }
  }

  Future<void> clearPin() async {
    try {
      await _storage.delete(key: _pinSaltKey);
      await _storage.delete(key: _pinHashKey);
    } catch (_) {}
  }

  Future<bool> isBiometricAvailable() async {
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      return supported && canCheck;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateWithBiometrics({
    String reason = 'Unlock your local ScanPocket documents',
  }) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
      );
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
