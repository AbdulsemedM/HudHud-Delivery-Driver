import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageService {
  final FlutterSecureStorage _secureStorage;

  // Storage keys
  static const String tokenKey = 'auth_token';
  static const String refreshTokenKey = 'refresh_token';
  static const String userIdKey = 'user_id';
  static const String userDataKey = 'user_data';
  static const String userPermissionsKey = 'user_permissions';
  static const String userNameKey = 'user_name';
  static const String userEmailKey = 'user_email';
  static const String userPhoneKey = 'user_phone';
  static const String userReferralCodeKey = 'user_referral_code';
  static const String userEmailVerifiedKey = 'user_email_verified';
  static const String userPhoneVerifiedKey = 'user_phone_verified';
  static const String userTypeKey = 'user_type';
  static const String driverModeKey = 'driver_mode';
  static const String applicationStatusKey = 'application_status';

  /// Whether the BACKEND said this account has a rider identity.
  ///
  /// Not derivable from [applicationStatusKey]: that falls back to
  /// ApplicationStatus.fromLegacyUserStatus(users.status), which maps
  /// `active` to `accepted` - so every customer would look like an approved
  /// rider. Written only from a `driver` block the API actually sent.
  static const String isRiderKey = 'is_rider';
  static const String statusReasonKey = 'status_reason';
  static const String idempotencyKeyPrefix = 'idempotency_key_';
  static const String pendingWalletTopUpIdsKey =
      'pending_wallet_topup_payment_ids';

  SecureStorageService({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage(
          aOptions: AndroidOptions(
            encryptedSharedPreferences: true,
          ),
        );

  // Save methods
  Future<void> saveToken(String token) async {
    await _secureStorage.write(key: tokenKey, value: token);
  }

  Future<void> saveRefreshToken(String refreshToken) async {
    await _secureStorage.write(key: refreshTokenKey, value: refreshToken);
  }

  Future<void> saveUserId(String userId) async {
    await _secureStorage.write(key: userIdKey, value: userId);
  }

  Future<void> saveUserData(String userData) async {
    await _secureStorage.write(key: userDataKey, value: userData);
  }

  Future<void> saveUserPermissions(String permissions) async {
    await _secureStorage.write(key: userPermissionsKey, value: permissions);
  }

  Future<void> saveUserName(String name) async {
    await _secureStorage.write(key: userNameKey, value: name);
  }

  Future<void> saveUserEmail(String email) async {
    await _secureStorage.write(key: userEmailKey, value: email);
  }

  Future<void> saveUserPhone(String phone) async {
    await _secureStorage.write(key: userPhoneKey, value: phone);
  }

  Future<void> saveUserReferralCode(String referralCode) async {
    await _secureStorage.write(key: userReferralCodeKey, value: referralCode);
  }

  Future<void> saveUserEmailVerified(bool isVerified) async {
    await _secureStorage.write(key: userEmailVerifiedKey, value: isVerified.toString());
  }

  Future<void> saveUserPhoneVerified(bool isVerified) async {
    await _secureStorage.write(key: userPhoneVerifiedKey, value: isVerified.toString());
  }

  Future<void> saveUserType(String type) async {
    await _secureStorage.write(key: userTypeKey, value: type);
  }

  Future<void> saveDriverMode(String mode) async {
    await _secureStorage.write(key: driverModeKey, value: mode);
  }

  Future<void> saveApplicationStatus(String status) async {
    await _secureStorage.write(key: applicationStatusKey, value: status);
  }

  /// Records whether the API returned a `driver` block for this account.
  /// Always called on sign-in, with false when it did not, so a stale true
  /// from an earlier session cannot survive into a new one.
  Future<void> saveIsRider(bool isRider) async {
    await _secureStorage.write(key: isRiderKey, value: isRider ? '1' : '0');
  }

  Future<bool> getIsRider() async {
    return await _secureStorage.read(key: isRiderKey) == '1';
  }

  Future<void> saveStatusReason(String? reason) async {
    if (reason == null || reason.isEmpty) {
      await _secureStorage.delete(key: statusReasonKey);
      return;
    }
    await _secureStorage.write(key: statusReasonKey, value: reason);
  }

  // Get methods
  Future<String?> getToken() async {
    return await _secureStorage.read(key: tokenKey);
  }

  Future<String?> getRefreshToken() async {
    return await _secureStorage.read(key: refreshTokenKey);
  }

  Future<String?> getUserId() async {
    return await _secureStorage.read(key: userIdKey);
  }

  Future<String?> getUserData() async {
    return await _secureStorage.read(key: userDataKey);
  }

  Future<String?> getUserPermissions() async {
    return await _secureStorage.read(key: userPermissionsKey);
  }

  Future<String?> getUserName() async {
    return await _secureStorage.read(key: userNameKey);
  }

  Future<String?> getUserEmail() async {
    return await _secureStorage.read(key: userEmailKey);
  }

  Future<String?> getUserPhone() async {
    return await _secureStorage.read(key: userPhoneKey);
  }

  Future<String?> getUserReferralCode() async {
    return await _secureStorage.read(key: userReferralCodeKey);
  }

  Future<bool> getUserEmailVerified() async {
    final value = await _secureStorage.read(key: userEmailVerifiedKey);
    return value == 'true';
  }

  Future<bool> getUserPhoneVerified() async {
    final value = await _secureStorage.read(key: userPhoneVerifiedKey);
    return value == 'true';
  }

  Future<String?> getUserType() async {
    return await _secureStorage.read(key: userTypeKey);
  }

  Future<String?> getDriverMode() async {
    return await _secureStorage.read(key: driverModeKey);
  }

  Future<String?> getApplicationStatus() async {
    return await _secureStorage.read(key: applicationStatusKey);
  }

  Future<String?> getStatusReason() async {
    return await _secureStorage.read(key: statusReasonKey);
  }

  // Delete methods
  Future<void> deleteToken() async {
    await _secureStorage.delete(key: tokenKey);
  }

  Future<void> deleteRefreshToken() async {
    await _secureStorage.delete(key: refreshTokenKey);
  }

  Future<void> deleteUserId() async {
    await _secureStorage.delete(key: userIdKey);
  }

  Future<void> deleteUserData() async {
    await _secureStorage.delete(key: userDataKey);
  }

  Future<void> deleteUserPermissions() async {
    await _secureStorage.delete(key: userPermissionsKey);
  }

  Future<void> deleteUserName() async {
    await _secureStorage.delete(key: userNameKey);
  }

  Future<void> deleteUserEmail() async {
    await _secureStorage.delete(key: userEmailKey);
  }

  Future<void> deleteUserPhone() async {
    await _secureStorage.delete(key: userPhoneKey);
  }

  Future<void> deleteUserReferralCode() async {
    await _secureStorage.delete(key: userReferralCodeKey);
  }

  Future<void> deleteUserEmailVerified() async {
    await _secureStorage.delete(key: userEmailVerifiedKey);
  }

  Future<void> deleteUserPhoneVerified() async {
    await _secureStorage.delete(key: userPhoneVerifiedKey);
  }

  Future<void> deleteUserType() async {
    await _secureStorage.delete(key: userTypeKey);
  }

  Future<void> saveIdempotencyKey(String scope, String key) async {
    await _secureStorage.write(key: '$idempotencyKeyPrefix$scope', value: key);
  }

  Future<String?> getIdempotencyKey(String scope) async {
    return await _secureStorage.read(key: '$idempotencyKeyPrefix$scope');
  }

  Future<void> deleteIdempotencyKey(String scope) async {
    await _secureStorage.delete(key: '$idempotencyKeyPrefix$scope');
  }

  Future<List<int>> getPendingWalletTopUpPaymentIds() async {
    final raw = await _secureStorage.read(key: pendingWalletTopUpIdsKey);
    if (raw == null || raw.trim().isEmpty) return <int>[];
    return raw
        .split(',')
        .map((part) => int.tryParse(part.trim()))
        .whereType<int>()
        .toList();
  }

  Future<void> savePendingWalletTopUpPaymentId(int paymentId) async {
    final ids = List<int>.from(await getPendingWalletTopUpPaymentIds());
    if (ids.contains(paymentId)) return;
    ids.add(paymentId);
    await _secureStorage.write(
      key: pendingWalletTopUpIdsKey,
      value: ids.join(','),
    );
  }

  Future<void> removePendingWalletTopUpPaymentId(int paymentId) async {
    final ids = List<int>.from(await getPendingWalletTopUpPaymentIds());
    ids.remove(paymentId);
    if (ids.isEmpty) {
      await _secureStorage.delete(key: pendingWalletTopUpIdsKey);
      return;
    }
    await _secureStorage.write(
      key: pendingWalletTopUpIdsKey,
      value: ids.join(','),
    );
  }

  // Clear session data only (preserves the remembered email/phone and the
  // app-lock flag, which LogoutHelper turns off itself).
  Future<void> clearSession() async {
    await deleteToken();
    await deleteRefreshToken();
    await deleteUserId();
    await deleteUserData();
    await deleteUserPermissions();
    await deleteUserName();
    await deleteUserEmail();
    await deleteUserPhone();
    await deleteUserReferralCode();
    await deleteUserEmailVerified();
    await deleteUserPhoneVerified();
    await deleteUserType();
    await _secureStorage.delete(key: driverModeKey);
    await _secureStorage.delete(key: applicationStatusKey);
    await _secureStorage.delete(key: isRiderKey);
    await _secureStorage.delete(key: statusReasonKey);
    await _secureStorage.delete(key: pendingWalletTopUpIdsKey);

    final allKeys = await _secureStorage.readAll();
    for (final key in allKeys.keys) {
      if (key.startsWith(idempotencyKeyPrefix)) {
        await _secureStorage.delete(key: key);
      }
    }
  }

  // Clear all data including credential storage keys.
  Future<void> clearAll() async {
    await _secureStorage.deleteAll();
  }

  // Check if token exists
  Future<bool> hasToken() async {
    final token = await getToken();
    return token != null && token.isNotEmpty;
  }
}