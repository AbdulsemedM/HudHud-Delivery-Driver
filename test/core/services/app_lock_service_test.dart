import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/services/app_lock_service.dart';
import 'package:local_auth/local_auth.dart';

class _MemoryStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

class _FakeLocalAuth extends Fake implements LocalAuthentication {
  _FakeLocalAuth({this.supported = true, this.result = true});

  final bool supported;
  final bool result;
  int prompts = 0;
  AuthenticationOptions? lastOptions;

  @override
  Future<bool> get canCheckBiometrics async => supported;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async =>
      supported ? [BiometricType.fingerprint] : [];

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<dynamic> authMessages = const [],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    prompts++;
    lastOptions = options;
    return result;
  }
}

void main() {
  AppLockService service(_MemoryStorage storage, _FakeLocalAuth auth) =>
      AppLockService(secureStorage: storage, localAuth: auth, isWeb: false);

  group('confirmPayment', () {
    test('passes without a prompt while the lock is off', () async {
      final auth = _FakeLocalAuth(result: false);
      final ok = await service(_MemoryStorage(), auth)
          .confirmPayment(reason: 'pay');
      expect(ok, isTrue);
      expect(auth.prompts, 0);
    });

    test('asks when the lock is on and follows the answer', () async {
      final storage = _MemoryStorage();
      final approve = _FakeLocalAuth(result: true);
      await service(storage, approve).setEnabled(true);
      expect(await service(storage, approve).confirmPayment(reason: 'pay'),
          isTrue);
      expect(approve.prompts, 1);
      // Device PIN fallback, so a failed sensor never locks the rider out.
      expect(approve.lastOptions?.biometricOnly, isFalse);

      final refuse = _FakeLocalAuth(result: false);
      expect(await service(storage, refuse).confirmPayment(reason: 'pay'),
          isFalse);
    });

    test('passes when the device can no longer authenticate', () async {
      final storage = _MemoryStorage();
      final auth = _FakeLocalAuth(supported: false, result: false);
      await service(storage, auth).setEnabled(true);
      expect(
          await service(storage, auth).confirmPayment(reason: 'pay'), isTrue);
      expect(auth.prompts, 0);
    });
  });

  test('purgeLegacyBiometricLogin wipes the stored password and flags',
      () async {
    final storage = _MemoryStorage()
      ..values.addAll({
        'biometric_credentials_blob':
            '{"identifier":"a@b.c","password":"secret"}',
        'biometric_login_enabled': 'true',
        'biometric_user_opted_out': 'false',
        'remember_me_enabled': 'true',
        AppLockService.enabledKey: 'true',
        AppLockService.rememberIdentifierKey: 'a@b.c',
        'auth_token': 'keep-me',
      });

    await service(storage, _FakeLocalAuth()).purgeLegacyBiometricLogin();

    for (final key in AppLockService.legacyKeys) {
      expect(storage.values.containsKey(key), isFalse, reason: key);
    }
    // Only the legacy login is removed; the new lock and the session stay.
    expect(storage.values[AppLockService.enabledKey], 'true');
    expect(storage.values[AppLockService.rememberIdentifierKey], 'a@b.c');
    expect(storage.values['auth_token'], 'keep-me');
  });

  test('remember me keeps the identifier only', () async {
    final storage = _MemoryStorage();
    final lock = service(storage, _FakeLocalAuth());

    await lock.rememberIdentifier('+251911000111', 'phone');
    final remembered = await lock.rememberedIdentifier();
    expect(remembered?.identifier, '+251911000111');
    expect(remembered?.fieldType, 'phone');
    expect(storage.values.values.any((v) => v.contains('password')), isFalse);

    await lock.forgetIdentifier();
    expect(await lock.rememberedIdentifier(), isNull);
  });
}
