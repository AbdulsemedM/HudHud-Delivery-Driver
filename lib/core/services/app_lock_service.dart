import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

/// Identifier (email or phone) remembered for the password form. Never a
/// password.
class RememberedIdentifier {
  const RememberedIdentifier({
    required this.identifier,
    required this.fieldType,
  });

  final String identifier;
  final String fieldType;
}

/// Optional biometric app lock.
///
/// Replaces the old biometric *login*, which stored the user's password on
/// the device and replayed it. Sign-in is now passwordless (phone + code) and
/// sessions persist, so biometrics guard the open app instead:
///  - when the lock is on, the app asks for fingerprint / face / device PIN
///    on cold start and after [relockAfter] in the background;
///  - wallet payments ask again via [confirmPayment].
///
/// Nothing secret is stored here: only an on/off flag and, for the hidden
/// password form, a remembered email or phone.
class AppLockService {
  AppLockService({
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
    bool? isWeb,
  })  : _storage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            ),
        _localAuth = localAuth ?? LocalAuthentication(),
        _isWeb = isWeb ?? kIsWeb;

  /// How long the app may sit in the background before it locks again.
  static const relockAfter = Duration(minutes: 2);

  static const enabledKey = 'app_lock_enabled';
  static const rememberIdentifierKey = 'remember_me_identifier';
  static const rememberFieldTypeKey = 'remember_me_field_type';

  /// Keys of the removed biometric login. `biometric_credentials_blob` held
  /// the user's password in plain JSON; `remember_me_enabled` drove pre-filling
  /// that password.
  static const legacyKeys = <String>[
    'biometric_credentials_blob',
    'biometric_login_enabled',
    'biometric_user_opted_out',
    'remember_me_enabled',
  ];

  final FlutterSecureStorage _storage;
  final LocalAuthentication _localAuth;
  final bool _isWeb;

  // --- Capability ---

  Future<bool> isDeviceSupported() async {
    if (_isWeb) return false;
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final supported = await _localAuth.isDeviceSupported();
      return canCheck || supported;
    } catch (_) {
      return false;
    }
  }

  Future<bool> prefersFaceIcon() async {
    if (_isWeb) return false;
    try {
      final types = await _localAuth.getAvailableBiometrics();
      return types.contains(BiometricType.face);
    } catch (_) {
      return false;
    }
  }

  /// Fingerprint / face, falling back to the device PIN or pattern so a
  /// failed sensor never locks a driver out of the app.
  Future<bool> authenticate({required String reason}) async {
    if (_isWeb) return false;
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } catch (e) {
      debugPrint('AppLockService.authenticate failed: $e');
      return false;
    }
  }

  // --- Lock flag ---

  Future<bool> isEnabled() async {
    try {
      return (await _storage.read(key: enabledKey)) == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (enabled) {
      await _storage.write(key: enabledKey, value: 'true');
    } else {
      await _storage.delete(key: enabledKey);
    }
  }

  /// Gate for a payment. True when the lock is off or the device cannot do
  /// biometrics (nothing to confirm with); otherwise asks the user.
  Future<bool> confirmPayment({required String reason}) async {
    if (!await isEnabled()) return true;
    if (!await isDeviceSupported()) return true;
    return authenticate(reason: reason);
  }

  // --- Remember me (identifier only) ---

  Future<RememberedIdentifier?> rememberedIdentifier() async {
    try {
      final identifier = await _storage.read(key: rememberIdentifierKey);
      if (identifier == null || identifier.isEmpty) return null;
      final fieldType =
          await _storage.read(key: rememberFieldTypeKey) ?? 'email';
      return RememberedIdentifier(identifier: identifier, fieldType: fieldType);
    } catch (_) {
      return null;
    }
  }

  Future<void> rememberIdentifier(String identifier, String fieldType) async {
    await _storage.write(key: rememberIdentifierKey, value: identifier);
    await _storage.write(key: rememberFieldTypeKey, value: fieldType);
  }

  Future<void> forgetIdentifier() async {
    await _storage.delete(key: rememberIdentifierKey);
    await _storage.delete(key: rememberFieldTypeKey);
  }

  // --- Migration ---

  /// Removes everything the old biometric login left on the device,
  /// including the stored password. Safe to call on every start.
  Future<void> purgeLegacyBiometricLogin() async {
    for (final key in legacyKeys) {
      try {
        await _storage.delete(key: key);
      } catch (e) {
        debugPrint('AppLockService purge of $key failed: $e');
      }
    }
  }
}
