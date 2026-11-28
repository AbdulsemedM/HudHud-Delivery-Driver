import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:hudhud_delivery_driver/core/auth/logout_helper.dart';
import 'package:hudhud_delivery_driver/core/config/app_config.dart';
import 'package:hudhud_delivery_driver/core/config/api_config.dart';
import 'package:hudhud_delivery_driver/core/constants/application_status.dart';
import 'package:hudhud_delivery_driver/core/constants/user_type_constants.dart';
import 'package:hudhud_delivery_driver/core/services/secure_storage_service.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/ethiopian_phone_number.dart';
import 'package:hudhud_delivery_driver/core/utils/forgot_password.dart';
import 'package:hudhud_delivery_driver/core/utils/image_upload_utils.dart';
import 'package:hudhud_delivery_driver/core/utils/logger.dart';
import 'package:hudhud_delivery_driver/core/models/user_model.dart';
import 'package:hudhud_delivery_driver/core/models/handyman_profile_model.dart';
import 'package:hudhud_delivery_driver/core/models/available_driver_requests.dart';
import 'package:hudhud_delivery_driver/core/models/location_update_result.dart';
import 'package:hudhud_delivery_driver/core/models/driver_account_standing.dart';
import 'package:hudhud_delivery_driver/core/models/driver_earnings_summary.dart';
import 'package:hudhud_delivery_driver/core/models/driver_financial_preview.dart';
import 'package:hudhud_delivery_driver/core/models/driver_heatmap.dart';
import 'package:hudhud_delivery_driver/core/models/driver_quest.dart';
import 'package:hudhud_delivery_driver/core/models/optional_feature_result.dart';
import 'package:hudhud_delivery_driver/core/models/finance_data_source.dart';
import 'package:hudhud_delivery_driver/core/models/branch_handoff.dart';
import 'package:hudhud_delivery_driver/core/models/collection_payment_result.dart';
import 'package:hudhud_delivery_driver/core/models/driver_current_status.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_estimate.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';
import 'package:hudhud_delivery_driver/core/models/available_food_order.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/core/models/food_dispatch_offer.dart';
import 'package:hudhud_delivery_driver/core/models/driver_wallet.dart';
import 'package:hudhud_delivery_driver/core/models/payment_initiate_result.dart';
import 'package:hudhud_delivery_driver/core/models/payment_method.dart';
import 'package:hudhud_delivery_driver/core/models/payment_status_result.dart';
import 'package:hudhud_delivery_driver/core/models/settlement.dart';
import 'package:hudhud_delivery_driver/core/models/wallet_transfer_lookup.dart';
import 'package:hudhud_delivery_driver/core/constants/payment_method_codes.dart';
import 'package:hudhud_delivery_driver/core/utils/device_utils.dart';
import 'package:hudhud_delivery_driver/core/utils/payment_methods_parser.dart';
import 'package:hudhud_delivery_driver/features/auth/data/models/driver_registration_data.dart';
import 'package:hudhud_delivery_driver/features/notifications/data/models/app_notification.dart';

enum RequestMethod { get, post, put, delete, patch }

class ApiService {
  /// Query values as strings. `Uri.replace(queryParameters:)` accepts only
  /// String or Iterable<String> and throws on anything else, before any
  /// request is sent: address search passed the map's lat/lng as doubles
  /// and every search "failed" without reaching the server. Nulls are
  /// dropped.
  static Map<String, dynamic>? queryStrings(Map<String, dynamic>? params) {
    if (params == null) return null;
    final out = <String, dynamic>{};
    params.forEach((key, value) {
      if (value == null) return;
      out[key] = value is Iterable
          ? value.where((e) => e != null).map((e) => '$e').toList()
          : '$value';
    });
    return out;
  }

  static const String _accountStandingUnavailableMessage =
      'Account standing is temporarily unavailable. Pull to retry.';
  static const String _walletUnavailableMessage =
      'Wallet details are temporarily unavailable. Pull to retry.';
  static const String _walletFallbackMessage =
      'Showing profile wallet balance while finance data is unavailable.';
  static const String _financeForbiddenMessage =
      'You do not have access to driver finance data.';
  static const String _financeNotFoundMessage =
      'Finance data could not be loaded. Pull to retry.';

  final http.Client _client;
  final SecureStorageService _secureStorage;
  final AppLogger _logger;

  ApiService({
    http.Client? client,
    required SecureStorageService secureStorage,
    required AppLogger logger,
  }) : _client = client ?? http.Client(),
        _secureStorage = secureStorage,
        _logger = logger;

  bool _useLegacyDriverLocationEndpoint = false;

  bool get _logQpayResponseRaw => kDebugMode;
  /// Upper bound for one JSON request. Without it a request on a dead mobile
  /// connection can hang until the OS gives up (minutes), leaving accept /
  /// complete buttons spinning mid-delivery. Callers pass a longer [timeout]
  /// for payment calls.
  static const Duration defaultRequestTimeout = Duration(seconds: 30);

  /// Multipart uploads (proof photos, documents) on slow networks.
  static const Duration uploadTimeout = Duration(seconds: 90);

  Future<Map<String, String>> _getHeaders() async {
    final token = await _secureStorage.getToken();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<dynamic> request({
    required String endpoint,
    required RequestMethod method,
    Map<String, dynamic>? queryParams,
    dynamic body,
    bool requiresAuth = true,
    bool acceptStaleLocation409 = false,
    bool logTraffic = true,
    bool logResponseRaw = false,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    final stopwatch = Stopwatch()..start();
    final url = Uri.parse('${AppConfig.baseUrl}$endpoint').replace(
      queryParameters: queryStrings(queryParams),
    );

    final headers = await _getHeaders();
    if (extraHeaders != null) {
      headers.addAll(extraHeaders);
    }
    http.Response response;

    Future<http.Response> sendRequest() async {
      switch (method) {
        case RequestMethod.get:
          return _client.get(url, headers: headers);
        case RequestMethod.post:
          return _client.post(
            url,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          );
        case RequestMethod.put:
          return _client.put(
            url,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          );
        case RequestMethod.delete:
          return _client.delete(
            url,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          );
        case RequestMethod.patch:
          return _client.patch(
            url,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          );
      }
    }

    try {
      if (logTraffic) {
        // Enhanced API request logging
        _logger.logApiRequest(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          headers: headers,
          body: body,
        );
      }

      response = await sendRequest().timeout(timeout ?? defaultRequestTimeout);

      stopwatch.stop();

      // Enhanced API response logging
      dynamic responseBody;
      try {
        responseBody = jsonDecode(response.body);
      } catch (e) {
        responseBody = response.body;
      }

      if (logTraffic) {
        _logger.logApiResponse(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          statusCode: response.statusCode,
          headers: response.headers,
          responseBody: responseBody,
          duration: stopwatch.elapsed,
          rawResponse: logResponseRaw,
        );
      }

      return _handleResponse(
        response,
        requiresAuth: requiresAuth,
        acceptStaleLocation409: acceptStaleLocation409,
      );
    } on SocketException catch (e, stackTrace) {
      stopwatch.stop();
      if (logTraffic) {
        _logger.logApiError(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          error: 'No Internet connection',
          stackTrace: stackTrace,
          duration: stopwatch.elapsed,
        );
      }
      throw NetworkException('No Internet connection', code: 'NETWORK');
    } on TimeoutException catch (e, stackTrace) {
      stopwatch.stop();
      if (logTraffic) {
        _logger.logApiError(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          error: e,
          stackTrace: stackTrace,
          duration: stopwatch.elapsed,
        );
      }
      // The server may still have processed the request: callers retry only
      // idempotent actions (accept / complete are idempotent server side).
      throw NetworkException('The request timed out', code: 'TIMEOUT');
    } on http.ClientException catch (e, stackTrace) {
      stopwatch.stop();
      if (logTraffic) {
        _logger.logApiError(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          error: e,
          stackTrace: stackTrace,
          duration: stopwatch.elapsed,
        );
      }
      throw NetworkException('Connection lost', code: 'NETWORK');
    } on AppException {
      rethrow;
    } catch (e, stackTrace) {
      stopwatch.stop();
      if (logTraffic) {
        _logger.logApiError(
          method: method.name.toUpperCase(),
          endpoint: url.toString(),
          error: e,
          stackTrace: stackTrace,
          duration: stopwatch.elapsed,
        );
      }
      throw ApiException('Failed to complete request: $e');
    }
  }

  Map<String, dynamic>? _parseErrorBody(String body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  String _errorMessage(String body, String fallback) {
    final map = _parseErrorBody(body);
    final message = map?['message']?.toString();
    if (message != null && message.isNotEmpty) return message;
    return fallback;
  }

  String? _errorCodeFromBody(String body) {
    final map = _parseErrorBody(body);
    final code = map?['code']?.toString();
    if (code != null && code.isNotEmpty) return code;
    // Some payment / wallet routes use `error_code`.
    final errorCode = map?['error_code']?.toString();
    if (errorCode != null && errorCode.isNotEmpty) return errorCode;
    return null;
  }

  /// Sends a multipart request with the upload timeout and the same
  /// transport-error mapping as [request].
  Future<dynamic> _sendMultipart(http.MultipartRequest request) async {
    try {
      final streamedResponse =
          await _client.send(request).timeout(uploadTimeout);
      final body =
          await streamedResponse.stream.bytesToString().timeout(uploadTimeout);
      return _handleResponse(http.Response(body, streamedResponse.statusCode));
    } on SocketException {
      throw NetworkException('No Internet connection', code: 'NETWORK');
    } on TimeoutException {
      throw NetworkException('The upload timed out', code: 'TIMEOUT');
    } on http.ClientException {
      throw NetworkException('Connection lost', code: 'NETWORK');
    }
  }

  String? _errorCodeFromException(AppException error) {
    if (error.code != null && error.code!.isNotEmpty) return error.code;
    final details = error.details;
    if (details is Map) {
      final code = details['code']?.toString();
      if (code != null && code.isNotEmpty) return code;
    }
    return null;
  }

  bool _isFinanceUnavailable(AppException error) {
    final code = _errorCodeFromException(error);
    return error is ServerException ||
        code == 'ACCOUNT_STANDING_UNAVAILABLE' ||
        code == 'WALLET_UNAVAILABLE' ||
        code == 'WALLET_TRANSACTIONS_UNAVAILABLE';
  }

  dynamic _errorDetails(String body) {
    final map = _parseErrorBody(body);
    if (map == null) return null;
    final reason = map['reason'];
    if (reason == null) return map;
    return map;
  }

  dynamic _handleResponse(
    http.Response response, {
    bool requiresAuth = true,
    bool acceptStaleLocation409 = false,
  }) {
    switch (response.statusCode) {
      case 200:
      case 201:
      case 202:
        if (response.body.isEmpty) return null;
        return jsonDecode(response.body);
      case 400:
        throw BadRequestException(
          _errorMessage(response.body, 'Bad request'),
          code: _errorCodeFromBody(response.body),
          details: _errorDetails(response.body),
        );
      case 401:
        if (requiresAuth) {
          // Fire-and-forget: clear session and send user to login.
          unawaited(LogoutHelper.handleUnauthenticated());
        }
        throw UnauthorizedException(
          _errorMessage(response.body, 'Unauthorized'),
          code: _errorCodeFromBody(response.body),
          details: _errorDetails(response.body),
        );
      case 403:
        // e.g. 403 DRIVER_CITY_MISMATCH keeps its code for the UI.
        throw ForbiddenException(
          _errorMessage(response.body, 'Forbidden'),
          code: _errorCodeFromBody(response.body),
          details: _errorDetails(response.body),
        );
      case 404:
        throw NotFoundException(
          _errorMessage(response.body, 'Not found'),
          code: _errorCodeFromBody(response.body),
          details: _errorDetails(response.body),
        );
      case 409:
        if (acceptStaleLocation409) {
          final stale = LocationUpdateResult.tryFromStaleConflict(
            _parseErrorBody(response.body),
          );
          if (stale != null) {
            return {
              'message': stale.message ?? 'Stale location ignored.',
              'stale': true,
              if (stale.location != null) 'location': stale.location,
            };
          }
        }
        throw ConflictException(
          _errorMessage(response.body, 'This job is no longer available.'),
          code: _errorCodeFromBody(response.body) ?? '409',
          details: _errorDetails(response.body),
        );
      case 410:
        throw GoneException(
          _errorMessage(response.body, 'This delivery is no longer available.'),
          code: _errorCodeFromBody(response.body) ?? '410',
          details: _errorDetails(response.body),
        );
      case 422:
        throw BadRequestException(
          _errorMessage(response.body, 'Invalid request'),
          code: _errorCodeFromBody(response.body) ?? '422',
          details: _errorDetails(response.body),
        );
      case 423:
        throw LockedException(
          _errorMessage(response.body, 'Action locked'),
          code: _errorCodeFromBody(response.body) ?? '423',
          details: _errorDetails(response.body),
        );
      case 429:
        throw TooManyRequestsException(
          _errorMessage(response.body, 'Too many requests'),
          code: _errorCodeFromBody(response.body) ?? '429',
          details: _errorDetails(response.body),
        );
      case 500:
      case 502:
      case 503:
      case 504:
        // 503 EXCHANGE_RATE_MISSING (retryable) on completion lands here.
        throw ServerException(
          _errorMessage(response.body, 'Server error'),
          code: _errorCodeFromBody(response.body) ?? '${response.statusCode}',
          details: _errorDetails(response.body),
        );
      default:
        throw ApiException(
          _errorMessage(
            response.body,
            'Request failed with status: ${response.statusCode}',
          ),
          code: '${response.statusCode}',
          details: _errorDetails(response.body),
        );
    }
  }

  // Convenience methods
  Future<dynamic> get(
    String endpoint, {
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
    bool logTraffic = true,
    bool logResponseRaw = false,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return request(
      endpoint: endpoint,
      method: RequestMethod.get,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
      logTraffic: logTraffic,
      logResponseRaw: logResponseRaw,
      extraHeaders: extraHeaders,
      timeout: timeout,
    );
  }

  Future<dynamic> post(
    String endpoint, {
    dynamic body,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
    bool acceptStaleLocation409 = false,
    bool logTraffic = true,
    bool logResponseRaw = false,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return request(
      endpoint: endpoint,
      method: RequestMethod.post,
      body: body,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
      acceptStaleLocation409: acceptStaleLocation409,
      logTraffic: logTraffic,
      logResponseRaw: logResponseRaw,
      extraHeaders: extraHeaders,
      timeout: timeout,
    );
  }

  Future<dynamic> put(
    String endpoint, {
    dynamic body,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return request(
      endpoint: endpoint,
      method: RequestMethod.put,
      body: body,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  Future<dynamic> delete(
    String endpoint, {
    dynamic body,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return request(
      endpoint: endpoint,
      method: RequestMethod.delete,
      body: body,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  Future<dynamic> patch(
    String endpoint, {
    dynamic body,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return request(
      endpoint: endpoint,
      method: RequestMethod.patch,
      body: body,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  // --- Admin API: users by type, get/update user, handyman profile ---

  /// List users filtered by type (driver, courier, handyman). Returns list of UserModel.
  /// Backend may return { data: [...] } or { users: [...] }; we accept both.
  Future<List<UserModel>> listUsersByType(String type, {String? status}) async {
    final queryParams = <String, dynamic>{'type': type};
    if (status != null && status.isNotEmpty) queryParams['status'] = status;
    final res = await get(ApiConfig.adminUsersEndpoint, queryParams: queryParams);
    if (res == null) return [];
    final raw = res['data'] ?? res['users'] ?? res;
    if (raw is! List) return [];
    return raw
        .map((e) => UserModel.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Get a single user by id.
  Future<UserModel?> getUserById(int userId) async {
    final res = await get('${ApiConfig.userByIdEndpoint}/$userId');
    if (res == null) return null;
    final userMap = res['data'] ?? res['user'] ?? res;
    if (userMap is! Map) return null;
    return UserModel.fromMap(Map<String, dynamic>.from(userMap));
  }

  /// Create user with given type (driver, courier, handyman). Backend may expect name, email, phone, password.
  Future<Map<String, dynamic>> createUser({
    required String name,
    required String email,
    required String phone,
    required String type,
    String? password,
    String? passwordConfirmation,
  }) async {
    final body = <String, dynamic>{
      'name': name,
      'email': email,
      'phone': EthiopianPhoneNumber.normalizeOrOriginal(phone),
      'type': type,
    };
    if (password != null && password.isNotEmpty) {
      body['password'] = password;
      body['password_confirmation'] = passwordConfirmation ?? password;
    }
    final res = await post(ApiConfig.adminUsersEndpoint, body: body);
    return Map<String, dynamic>.from(res as Map);
  }

  /// Update user status (e.g. active, suspended). Uses PATCH /api/users/:id.
  Future<Map<String, dynamic>> updateUserStatus(int userId, String status) async {
    final res = await patch('${ApiConfig.userByIdEndpoint}/$userId', body: {'status': status});
    return Map<String, dynamic>.from(res as Map);
  }

  /// Update user fields (name, email, phone, status). Partial update.
  Future<Map<String, dynamic>> updateUser(int userId, Map<String, dynamic> fields) async {
    final res = await patch('${ApiConfig.userByIdEndpoint}/$userId', body: fields);
    return Map<String, dynamic>.from(res as Map);
  }

  /// Admin: one handyman by user id (GET /api/admin/handyman/{id}). The
  /// response is the user with profile fields flattened in, plus
  /// `handyman_profile` (detailed view).
  Future<HandymanProfileModel?> getHandymanProfileByUserId(int userId) async {
    try {
      final res = await get(ApiConfig.adminHandymanEndpoint(userId));
      if (res is! Map) return null;
      final root = res['data'] is Map ? res['data'] as Map : res;
      final profileMap =
          root['handyman_profile'] is Map ? root['handyman_profile'] : root;
      return HandymanProfileModel.fromMap(
        Map<String, dynamic>.from(profileMap as Map),
      );
    } catch (_) {
      return null;
    }
  }

  /// The signed-in handyman updates their own profile
  /// (POST /api/handyman/profile; skills, hourly_rate, service_radius,
  /// address, bio, ...).
  Future<Map<String, dynamic>> updateOwnHandymanProfile(
    Map<String, dynamic> fields,
  ) async {
    final res = await post(ApiConfig.handymanAuthProfileEndpoint, body: fields);
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Extracts the user object from profile API responses (multiple envelopes).
  Map<String, dynamic>? _extractUserFromProfile(dynamic response) {
    if (response is! Map) return null;

    final user = response['user'];
    if (user is Map) return Map<String, dynamic>.from(user);

    final data = response['data'];
    if (data is Map) {
      final nestedUser = data['user'];
      if (nestedUser is Map) return Map<String, dynamic>.from(nestedUser);
      if (data['id'] != null) return Map<String, dynamic>.from(data);
    }

    if (response['id'] != null) return Map<String, dynamic>.from(response);
    return null;
  }

  /// GET /api/profile — reads phone_verified_at and related user fields.
  /// Falls back to role-specific profile endpoints when /profile is unavailable.
  Future<Map<String, dynamic>?> getUserProfile() async {
    try {
      final res = await get(ApiConfig.profileEndpoint);
      final user = _extractUserFromProfile(res);
      if (user != null) return user;
    } on NotFoundException {
      // Fall through to role-specific profile.
    } catch (_) {
      // Fall through to role-specific profile.
    }

    final userType = await _secureStorage.getUserType();
    final Map<String, dynamic>? profile;
    if (UserTypeConstants.isHandyman(userType)) {
      profile = await getHandymanProfile();
    } else {
      profile = await getDriverProfile();
    }
    return _extractUserFromProfile(profile);
  }

  /// Phone registered on the authenticated account (profile is authoritative).
  Future<String?> getRegisteredPhone() async {
    final user = await getUserProfile();
    final profilePhone = user?['phone']?.toString().trim();
    if (profilePhone != null && profilePhone.isNotEmpty) {
      return profilePhone;
    }

    final stored = await _secureStorage.getUserPhone();
    final trimmed = stored?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return null;
  }

  /// Phone payload for verification endpoints — must match backend user.phone.
  String _phoneForVerificationApi(String phone) => phone.trim();

  /// Persists user fields from login/profile refresh into secure storage.
  static Future<void> persistLoginUser(
    Map<String, dynamic> userData, {
    SecureStorageService? secureStorage,
  }) async {
    final storage = secureStorage ?? SecureStorageService();

    await storage.saveUserData(jsonEncode(userData));

    final id = userData['id'];
    if (id != null) {
      await storage.saveUserId(id.toString());
    }
    final name = userData['name'];
    if (name != null) {
      await storage.saveUserName(name.toString());
    }
    final email = userData['email'];
    if (email != null) {
      await storage.saveUserEmail(email.toString());
    }
    final phone = userData['phone'];
    if (phone != null) {
      await storage.saveUserPhone(phone.toString().trim());
    }
    final referralCode = userData['referral_code'];
    if (referralCode != null) {
      await storage.saveUserReferralCode(referralCode.toString());
    }

    await storage.saveUserEmailVerified(userData['email_verified_at'] != null);
    await storage.saveUserPhoneVerified(userData['phone_verified_at'] != null);

    final type = userData['type'];
    if (type != null) {
      await storage.saveUserType(type.toString());
    }
  }

  /// Re-fetches profile and updates stored verification timestamps.
  Future<Map<String, dynamic>> refreshVerificationStatus() async {
    final user = await getUserProfile();
    if (user == null) {
      return {
        'success': false,
        'message': 'Failed to load profile',
      };
    }

    await persistLoginUser(user, secureStorage: _secureStorage);

    return {
      'success': true,
      'phoneVerified': user['phone_verified_at'] != null,
      'emailVerified': user['email_verified_at'] != null,
      'user': user,
    };
  }

  Future<Map<String, dynamic>> _handleVerificationHttpResponse(
    http.Response response,
    dynamic responseData,
  ) async {
    if (response.statusCode == 200) {
      final message = responseData is Map
          ? responseData['message']?.toString()
          : null;
      return {
        'success': true,
        'data': responseData,
        'message': message ?? 'Success',
      };
    }

    if (response.statusCode == 401) {
      await _secureStorage.clearAll();
      return {
        'success': false,
        'unauthenticated': true,
        'data': responseData,
        'message': extractApiErrorMessage(
          responseData,
          fallback: 'Unauthenticated.',
        ),
      };
    }

    if (response.statusCode == 422) {
      return {
        'success': false,
        'data': responseData,
        'message': extractApiErrorMessage(
          responseData,
          fallback: 'Validation failed',
        ),
      };
    }

    if (response.statusCode >= 500) {
      return {
        'success': false,
        'data': responseData,
        'message': extractApiErrorMessage(
          responseData,
          fallback: 'Server Error',
        ),
      };
    }

    return {
      'success': false,
      'data': responseData,
      'message': extractApiErrorMessage(responseData),
    };
  }

  /// Get driver profile (GET /api/driver/driver/profile).
  /// Returns full response including user, driver_profile, verification_status.
  /// verification_status contains license_verified, vehicle_registration_verified, etc.
  Future<Map<String, dynamic>?> getDriverProfile() async {
    try {
      final res = await get(ApiConfig.driverProfileEndpoint);
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// GET /api/driver/driver/application-status
  Future<Map<String, dynamic>?> getDriverApplicationStatus() async {
    try {
      final res = await get(ApiConfig.driverApplicationStatusEndpoint);
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// Get handyman profile (GET /api/handyman/profile).
  /// Returns the full handyman user object including:
  /// id, name, email, phone, status, avatar_url, average_rating, ratings_count,
  /// skills (array), service_type, hourly_rate, experience_years, service_radius,
  /// address, latitude, longitude, is_verified, is_available, bio,
  /// nested handyman_profile, and recent_services.
  Future<Map<String, dynamic>?> getHandymanProfile() async {
    try {
      final res = await get(ApiConfig.handymanAuthProfileEndpoint);
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// Get available service requests for handyman (GET /api/handyman/requests/available).
  Future<List<Map<String, dynamic>>> getHandymanServiceRequests() async {
    try {
      final res = await get(ApiConfig.handymanServiceRequestsEndpoint);
      if (res == null) return [];
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      if (res is Map && res['data'] != null) {
        final data = res['data'];
        if (data is List) {
          return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Get handyman earnings (GET /api/handyman/earnings).
  Future<Map<String, dynamic>?> getHandymanEarnings() async {
    try {
      final res = await get(ApiConfig.handymanEarningsEndpoint);
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// Accept a service request (POST /api/handyman/requests/:id/accept).
  Future<Map<String, dynamic>> acceptHandymanServiceRequest(int requestId) async {
    final res = await post(
      ApiConfig.handymanRequestActionEndpoint(requestId, 'accept'),
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Start a service request (POST /api/handyman/requests/:id/start).
  Future<Map<String, dynamic>> startHandymanServiceRequest(int requestId) async {
    final res = await post(
      ApiConfig.handymanRequestActionEndpoint(requestId, 'start'),
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Complete a service request (POST /api/handyman/requests/:id/complete).
  Future<Map<String, dynamic>> completeHandymanServiceRequest(int requestId) async {
    final res = await post(
      ApiConfig.handymanRequestActionEndpoint(requestId, 'complete'),
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Cancel a service request (POST /api/handyman/requests/:id/cancel).
  Future<Map<String, dynamic>> cancelHandymanServiceRequest(int requestId) async {
    final res = await post(
      ApiConfig.handymanRequestActionEndpoint(requestId, 'cancel'),
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Get driver ride history (GET /api/driver/driver/history).
  /// Returns paginated response: current_page, data (list of orders), total, last_page, per_page, etc.
  /// Each order has order_number, total_amount, status, delivery_address, delivered_at, customer, vendor, etc.
  Future<Map<String, dynamic>?> getDriverHistory({int page = 1}) async {
    try {
      final res = await get(
        ApiConfig.driverHistoryEndpoint,
        queryParams: {'page': page.toString()},
      );
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// Get driver earnings (GET /api/driver/driver/earnings).
  /// Returns total_earnings, weekly_earnings, current_balance, transactions (list with amount, description, date, from, status, etc.).
  Future<Map<String, dynamic>?> getDriverEarnings() async {
    try {
      final res = await get(ApiConfig.driverEarningsEndpoint);
      if (res == null) return null;
      return Map<String, dynamic>.from(res as Map);
    } catch (_) {
      return null;
    }
  }

  /// Financial preview before accepting a delivery.
  Future<DriverFinancialPreview?> getDeliveryFinancialPreview(
    int deliveryId,
  ) async {
    try {
      final res = await get(
        ApiConfig.driverDeliveryFinancialPreviewEndpoint(deliveryId),
      );
      return DriverFinancialPreview.fromJson(res);
    } on NotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Driver account standing (wallet, limits, amount owed).
  Future<FinanceFetchResult<DriverAccountStanding>> getDriverAccountStanding({
    DriverAccountStanding? cached,
  }) async {
    try {
      final res = await get(ApiConfig.driverAccountStandingEndpoint);
      final standing = DriverAccountStanding.fromJson(res);
      if (standing == null) {
        return FinanceFetchResult(
          data: cached,
          outcome: cached != null
              ? FinanceFetchOutcome.unavailable
              : FinanceFetchOutcome.error,
          source: cached != null
              ? FinanceDataSource.cached
              : FinanceDataSource.primary,
          message: _accountStandingUnavailableMessage,
        );
      }
      return FinanceFetchResult(data: standing);
    } on UnauthorizedException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.unauthorized,
      );
    } on ForbiddenException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.forbidden,
        message: _financeForbiddenMessage,
      );
    } on NotFoundException {
      return FinanceFetchResult(
        data: cached,
        outcome: FinanceFetchOutcome.notFound,
        source: cached != null
            ? FinanceDataSource.cached
            : FinanceDataSource.primary,
        message: cached != null
            ? _accountStandingUnavailableMessage
            : _financeNotFoundMessage,
      );
    } on AppException catch (e) {
      if (_isFinanceUnavailable(e)) {
        if (cached != null) {
          return FinanceFetchResult(
            data: cached,
            outcome: FinanceFetchOutcome.unavailable,
            source: FinanceDataSource.cached,
            message: _accountStandingUnavailableMessage,
          );
        }
        final fallback = await _fallbackAccountStandingFromProfile(
          _walletFallbackMessage,
        );
        if (fallback != null) {
          return FinanceFetchResult(
            data: fallback,
            source: FinanceDataSource.fallback,
            message: _walletFallbackMessage,
          );
        }
        return const FinanceFetchResult(
          outcome: FinanceFetchOutcome.unavailable,
          message: _accountStandingUnavailableMessage,
        );
      }
      return FinanceFetchResult(
        data: cached,
        outcome: cached != null
            ? FinanceFetchOutcome.unavailable
            : FinanceFetchOutcome.error,
        source: cached != null
            ? FinanceDataSource.cached
            : FinanceDataSource.primary,
        message: _accountStandingUnavailableMessage,
      );
    } catch (_) {
      if (cached != null) {
        return FinanceFetchResult(
          data: cached,
          outcome: FinanceFetchOutcome.unavailable,
          source: FinanceDataSource.cached,
          message: _accountStandingUnavailableMessage,
        );
      }
      final fallback = await _fallbackAccountStandingFromProfile(
        _walletFallbackMessage,
      );
      if (fallback != null) {
        return FinanceFetchResult(
          data: fallback,
          source: FinanceDataSource.fallback,
          message: _walletFallbackMessage,
        );
      }
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.error,
        message: _accountStandingUnavailableMessage,
      );
    }
  }

  /// Settlement summary for a date range.
  Future<SettlementSummary?> getSettlementSummary({
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      final params = <String, String>{};
      if (from != null) {
        params['from'] = _formatDateParam(from);
      }
      if (to != null) {
        params['to'] = _formatDateParam(to);
      }
      final res = await get(
        ApiConfig.driverSettlementSummaryEndpoint,
        queryParams: params.isEmpty ? null : params,
      );
      return SettlementSummary.fromJson(res);
    } catch (_) {
      return null;
    }
  }

  /// Paginated settlement batches.
  Future<({List<SettlementBatch> batches, SettlementListMeta meta})>
      getSettlements({int page = 1, int perPage = 20}) async {
    try {
      final res = await get(
        ApiConfig.driverSettlementsEndpoint,
        queryParams: {
          'page': page.toString(),
          'per_page': perPage.toString(),
        },
      );
      return (
        batches: SettlementBatch.listFromJson(res),
        meta: SettlementListMeta.fromJson(res),
      );
    } catch (_) {
      return (
        batches: const <SettlementBatch>[],
        meta: const SettlementListMeta(),
      );
    }
  }

  /// Single settlement batch detail.
  Future<SettlementBatch?> getSettlementDetail(String id) async {
    try {
      final res = await get(ApiConfig.driverSettlementDetailEndpoint(id));
      return SettlementBatch.detailFromJson(res);
    } catch (_) {
      return null;
    }
  }

  /// Driver wallet balance. Prefers GET /wallet (handbook), falls back to legacy.
  Future<FinanceFetchResult<DriverWallet>> getDriverWallet({
    DriverWallet? cached,
  }) async {
    try {
      dynamic res;
      try {
        res = await get(ApiConfig.walletEndpoint);
      } on NotFoundException {
        res = await get(ApiConfig.driverWalletEndpoint);
      } on AppException catch (e) {
        if (e is ForbiddenException || e is UnauthorizedException) rethrow;
        res = await get(ApiConfig.driverWalletEndpoint);
      }
      final parsed = DriverWallet.fromJson(res);
      if (parsed == null) {
        return FinanceFetchResult(
          data: cached,
          outcome: cached != null
              ? FinanceFetchOutcome.unavailable
              : FinanceFetchOutcome.error,
          source: cached != null ? FinanceDataSource.cached : FinanceDataSource.primary,
          message: _walletUnavailableMessage,
        );
      }
      return FinanceFetchResult(data: parsed);
    } on UnauthorizedException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.unauthorized,
      );
    } on ForbiddenException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.forbidden,
        message: _financeForbiddenMessage,
      );
    } on NotFoundException {
      return FinanceFetchResult(
        data: cached,
        outcome: FinanceFetchOutcome.notFound,
        source: cached != null ? FinanceDataSource.cached : FinanceDataSource.primary,
        message: cached != null ? _walletUnavailableMessage : _financeNotFoundMessage,
      );
    } on AppException catch (e) {
      if (_isFinanceUnavailable(e)) {
        if (cached != null) {
          return FinanceFetchResult(
            data: cached,
            outcome: FinanceFetchOutcome.unavailable,
            source: FinanceDataSource.cached,
            message: _walletUnavailableMessage,
          );
        }
        final fallback = await _driverWalletFromProfileFallback();
        if (fallback != null) {
          return FinanceFetchResult(
            data: fallback,
            source: FinanceDataSource.fallback,
            message: _walletFallbackMessage,
          );
        }
        return const FinanceFetchResult(
          outcome: FinanceFetchOutcome.unavailable,
          message: _walletUnavailableMessage,
        );
      }
      return FinanceFetchResult(
        data: cached,
        outcome: cached != null
            ? FinanceFetchOutcome.unavailable
            : FinanceFetchOutcome.error,
        source: cached != null ? FinanceDataSource.cached : FinanceDataSource.primary,
        message: _walletUnavailableMessage,
      );
    } catch (_) {
      if (cached != null) {
        return FinanceFetchResult(
          data: cached,
          outcome: FinanceFetchOutcome.unavailable,
          source: FinanceDataSource.cached,
          message: _walletUnavailableMessage,
        );
      }
      final fallback = await _driverWalletFromProfileFallback();
      if (fallback != null) {
        return FinanceFetchResult(
          data: fallback,
          source: FinanceDataSource.fallback,
          message: _walletFallbackMessage,
        );
      }
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.error,
        message: _walletUnavailableMessage,
      );
    }
  }

  Future<DriverWallet?> _driverWalletFromProfileFallback() async {
    final profile = await getDriverProfile();
    if (profile == null) return null;
    final fallback = _driverWalletFromProfile(profile);
    return fallback?.copyWith(
      source: FinanceDataSource.fallback,
      sourceMessage: _walletFallbackMessage,
    );
  }

  Future<DriverAccountStanding?> _fallbackAccountStandingFromProfile(
    String message,
  ) async {
    final profile = await getDriverProfile();
    if (profile == null) return null;
    final standing = _driverAccountStandingFromProfile(profile);
    return standing?.copyWith(
      source: FinanceDataSource.fallback,
      sourceMessage: message,
    );
  }

  DriverWallet? _driverWalletFromProfile(Map<String, dynamic> profile) {
    final wallet = profile['wallet'];
    if (wallet is! Map) return null;
    return DriverWallet.fromJson({
      'data': {'wallet': Map<String, dynamic>.from(wallet)},
    });
  }

  DriverAccountStanding? _driverAccountStandingFromProfile(
    Map<String, dynamic> profile,
  ) {
    final walletMap = profile['wallet'];
    final statsMap = profile['statistics'];
    return DriverAccountStanding.fromJson({
      'data': {
        if (walletMap is Map)
          'wallet': {
            'balance': walletMap['balance'],
            'currency': walletMap['currency'],
          },
        if (statsMap is Map)
          'summary': {
            'total_deliveries': statsMap['total_deliveries'],
            'total_earnings': statsMap['total_earnings'],
            'completion_rate': statsMap['completion_rate'],
          },
      },
    });
  }

  /// Wallet transaction history.
  Future<FinanceFetchResult<WalletTransactionsPage>> getWalletTransactions({
    int page = 1,
    int perPage = 20,
    WalletTransactionsPage? cached,
  }) async {
    final safePerPage = perPage.clamp(1, 100);
    try {
      final res = await get(
        ApiConfig.driverWalletTransactionsEndpoint,
        queryParams: {
          'page': page.toString(),
          'per_page': safePerPage.toString(),
        },
      );
      final parsed = WalletTransactionsPage.fromJson(res);
      return FinanceFetchResult(data: parsed);
    } on UnauthorizedException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.unauthorized,
      );
    } on ForbiddenException {
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.forbidden,
        message: _financeForbiddenMessage,
      );
    } on AppException catch (e) {
      if (_isFinanceUnavailable(e)) {
        if (cached != null) {
          return FinanceFetchResult(
            data: cached,
            outcome: FinanceFetchOutcome.unavailable,
            source: FinanceDataSource.cached,
            message: _walletUnavailableMessage,
          );
        }
      }
      return FinanceFetchResult(
        data: cached,
        outcome: cached != null
            ? FinanceFetchOutcome.unavailable
            : FinanceFetchOutcome.error,
        source: cached != null ? FinanceDataSource.cached : FinanceDataSource.primary,
        message: _walletUnavailableMessage,
      );
    } catch (_) {
      if (cached != null) {
        return FinanceFetchResult(
          data: cached,
          outcome: FinanceFetchOutcome.unavailable,
          source: FinanceDataSource.cached,
          message: _walletUnavailableMessage,
        );
      }
      return const FinanceFetchResult(
        outcome: FinanceFetchOutcome.error,
        message: _walletUnavailableMessage,
      );
    }
  }

  static const Duration _paymentRequestTimeout = Duration(minutes: 3);

  /// Request wallet withdrawal / cash out (handbook: POST /wallet/withdraw).
  Future<Map<String, dynamic>> postWalletWithdraw({
    required double amount,
    String currency = 'ETB',
    String? paymentMethodCode,
    Map<String, dynamic>? paymentDetails,
    String? idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'amount': amount,
      'currency': currency,
    };
    if (paymentMethodCode != null && paymentMethodCode.isNotEmpty) {
      body['payment_method_code'] = paymentMethodCode;
    }
    if (paymentDetails != null && paymentDetails.isNotEmpty) {
      body['payment_details'] = paymentDetails;
    }
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      body['idempotency_key'] = idempotencyKey;
    }

    dynamic res;
    try {
      res = await post(
        ApiConfig.walletWithdrawEndpoint,
        body: body,
        extraHeaders: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? {'Idempotency-Key': idempotencyKey}
            : null,
        // Payouts can call the provider synchronously.
        timeout: _paymentRequestTimeout,
      );
    } on NotFoundException {
      res = await post(
        ApiConfig.driverWalletWithdrawEndpoint,
        body: body,
        timeout: _paymentRequestTimeout,
      );
    }
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// GET /api/payments/methods?type=&currency= when [type] is set;
  /// falls back to GET /api/payment-methods on 404 or empty list.
  Future<List<PaymentMethod>> getPaymentMethods({
    Set<String>? allowedCodes,
    String? type,
    String? currency,
  }) async {
    final query = <String, dynamic>{};
    if (type != null && type.isNotEmpty) query['type'] = type;
    if (currency != null && currency.isNotEmpty) query['currency'] = currency;

    if (query.isNotEmpty) {
      try {
        final res = await get(
          ApiConfig.paymentsMethodsEndpoint,
          queryParams: query,
        );
        final parsed = parsePaymentMethodsList(
          res,
          allowedCodes: allowedCodes,
        );
        if (parsed.isNotEmpty) return parsed;
      } on NotFoundException {
        // Older backends only expose /payment-methods.
      } catch (_) {}
    }

    try {
      final res = await get(ApiConfig.paymentMethodsEndpoint);
      return parsePaymentMethodsList(
        res,
        allowedCodes: allowedCodes,
      );
    } catch (_) {
      return const [];
    }
  }

  /// POST /api/payments/initiate
  Future<PaymentInitiateResult> initiatePayment({
    required String paymentMethodCode,
    required String type,
    required double amount,
    required Map<String, dynamic> paymentDetails,
    String? currency,
    int? packageDeliveryId,
    int? orderId,
    int? rideId,
    required String idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'payment_method_code': paymentMethodCode,
      'type': type,
      'amount': amount,
      'payment_details': paymentDetails,
    };
    if (currency != null && currency.isNotEmpty) body['currency'] = currency;
    if (packageDeliveryId != null) {
      body['package_delivery_id'] = packageDeliveryId;
    }
    if (orderId != null) body['order_id'] = orderId;
    if (rideId != null) body['ride_id'] = rideId;

    final res = await post(
      ApiConfig.paymentsInitiateEndpoint,
      body: body,
      extraHeaders: {'Idempotency-Key': idempotencyKey},
      timeout: _paymentRequestTimeout,
    );
    return PaymentInitiateResult.fromJson(res);
  }

  /// GET /api/payments/{id}/status
  Future<PaymentStatusResult> getPaymentStatus(int paymentId) async {
    final res = await get(
      ApiConfig.paymentStatusEndpoint(paymentId),
      logResponseRaw: _logQpayResponseRaw,
    );
    return PaymentStatusResult.fromJson(res);
  }

  /// POST /api/services/delivery/{id}/retry-payment
  Future<PaymentInitiateResult> retryDeliveryPayment({
    required int deliveryId,
    required String paymentMethod,
    String? paymentPhone,
  }) async {
    final body = <String, dynamic>{
      'payment_method': paymentMethod,
    };
    if (paymentPhone != null && paymentPhone.isNotEmpty) {
      body['payment_phone'] = paymentPhone;
    }
    final res = await post(
      ApiConfig.deliveryRetryPaymentEndpoint(deliveryId),
      body: body,
      timeout: _paymentRequestTimeout,
    );
    return PaymentInitiateResult.fromJson(res);
  }

  /// Canonical wallet QPay path per HudHud contract ("follow the existing top-up flow").
  /// Uses POST /api/wallet/topup — not POST /api/payments/initiate.
  Future<PaymentInitiateResult> postWalletTopUp({
    required String paymentMethodCode,
    required double amount,
    required String currency,
    required Map<String, dynamic> paymentDetails,
    required String idempotencyKey,
  }) async {
    final res = await post(
      ApiConfig.walletTopUpEndpoint,
      body: {
        'payment_method_code': paymentMethodCode,
        'amount': amount,
        'currency': currency,
        'payment_details': paymentDetails,
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
      timeout: _paymentRequestTimeout,
      logResponseRaw: _logQpayResponseRaw,
    );
    return PaymentInitiateResult.fromJson(res);
  }

  /// POST /api/wallet/transfer/lookup
  Future<WalletTransferLookupResult> lookupWalletTransferRecipient(
    String identifier,
  ) async {
    final res = await post(
      ApiConfig.walletTransferLookupEndpoint,
      body: {'identifier': identifier.trim()},
    );
    return WalletTransferLookupResult.fromJson(res);
  }

  /// POST /api/wallet/transfer
  Future<Map<String, dynamic>> postWalletTransfer({
    required int recipientUserId,
    required double amount,
    required String currency,
    String? note,
    required String idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'recipient_user_id': recipientUserId,
      'amount': amount,
      'currency': currency,
      'idempotency_key': idempotencyKey,
    };
    if (note != null && note.trim().isNotEmpty) body['note'] = note.trim();

    final res = await post(
      ApiConfig.walletTransferEndpoint,
      body: body,
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Default electronic methods when API list is empty.
  /// eBirr Kaafi is omitted — availability is server-authoritative (`can_use`).
  List<PaymentMethod> defaultDropOffElectronicMethods() {
    final methods = PaymentMethodCodes.kDropOffElectronicCodes
        .where((code) => code != PaymentMethodCodes.qpay)
        .where((code) => code != PaymentMethodCodes.ebirrKaafi)
        .map(
          (code) => PaymentMethod(
            code: code,
            name: _defaultMethodLabel(code),
            enabled: true,
          ),
        )
        .toList();
    return PaymentMethodCodes.sortDropOffMethods(
      methods,
      codeOf: (m) => m.code,
    );
  }

  List<PaymentMethod> defaultWalletFundingMethods() {
    return PaymentMethodCodes.kWalletFundingMethodCodes.map(
      (code) => PaymentMethod(
        code: code,
        name: _defaultMethodLabel(code),
        enabled: true,
        canUse: code != PaymentMethodCodes.qpay,
        requiresQr: code == PaymentMethodCodes.qpay,
        supportsQrPayment: code == PaymentMethodCodes.qpay,
      ),
    ).toList();
  }

  /// Resolves a usable QPay method from the registry (any type), if available.
  Future<PaymentMethod?> resolveUsableQpay({String? currency}) async {
    Future<PaymentMethod?> fromType(String? type) async {
      final methods = await getPaymentMethods(
        allowedCodes: {PaymentMethodCodes.qpay},
        type: type,
        currency: currency,
      );
      for (final method in methods) {
        if (method.canInitiateQpay) return method;
      }
      return null;
    }

    return await fromType('wallet') ??
        await fromType('delivery') ??
        await fromType(null);
  }

  String _defaultMethodLabel(String code) {
    switch (code) {
      case PaymentMethodCodes.waafi:
        return 'Waafi Pay';
      case PaymentMethodCodes.edahab:
        return 'eDahab';
      case PaymentMethodCodes.sahay:
        return 'Sahay';
      case PaymentMethodCodes.ebirr:
        return 'eBirr';
      case PaymentMethodCodes.ebirrKaafi:
        return 'eBirr (Kaafi)';
      case PaymentMethodCodes.ebirrCoop:
        return 'eBirr (Coop)';
      case PaymentMethodCodes.cash:
        return 'Cash';
      case PaymentMethodCodes.qpay:
        return 'QPay';
      default:
        return code;
    }
  }

  /// Driver earnings statistics (new API).
  Future<DriverEarningsSummary?> getDriverEarningsStats() async {
    try {
      final res = await get(ApiConfig.driverEarningsStatsEndpoint);
      return DriverEarningsSummary.fromStatsJson(res);
    } on NotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Weekly earnings summary.
  Future<WeeklyEarningsSummary?> getWeeklyEarningsSummary({
    DateTime? weekStart,
  }) async {
    try {
      final params = weekStart != null
          ? <String, String>{'week_start': _formatDateParam(weekStart)}
          : null;
      final res = await get(
        ApiConfig.driverEarningsWeeklySummaryEndpoint,
        queryParams: params,
      );
      return WeeklyEarningsSummary.fromJson(res);
    } on NotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Earnings breakdown by dimension.
  Future<Map<String, dynamic>?> getEarningsBreakdown({
    String? period,
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      final params = <String, String>{};
      if (period != null) params['period'] = period;
      if (from != null) params['from'] = _formatDateParam(from);
      if (to != null) params['to'] = _formatDateParam(to);
      final res = await get(
        ApiConfig.driverEarningsBreakdownEndpoint,
        queryParams: params.isEmpty ? null : params,
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return null;
    } on NotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Driver performance metrics.
  Future<Map<String, dynamic>?> getDriverPerformance({
    String timeframe = 'month',
  }) async {
    try {
      final res = await get(
        ApiConfig.driverPerformanceEndpoint,
        queryParams: {'timeframe': timeframe},
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return null;
    } catch (_) {
      return null;
    }
  }

  // --- Phase 3: demand heatmap + peak quests (server-flagged) ---

  static const String _featureDisabledCode = 'FEATURE_DISABLED';

  /// True when [error] means the optional feature is not available on this
  /// backend (route missing, flag off, or not allowed for this account).
  bool _isOptionalFeatureUnavailable(AppException error) {
    if (error is NotFoundException || error is ForbiddenException) return true;
    return _errorCodeFromException(error) == _featureDisabledCode;
  }

  /// Demand heatmap cells around the driver's market.
  /// Never throws: returns `disabled` when the flag is off / route missing,
  /// `failed` on transient errors.
  Future<OptionalFeatureResult<DriverHeatmap>> getDriverHeatmap() async {
    try {
      final res = await get(
        ApiConfig.driverHeatmapEndpoint,
        logTraffic: false,
        timeout: const Duration(seconds: 15),
      );
      final heatmap = DriverHeatmap.fromJson(res);
      if (heatmap == null) return const OptionalFeatureResult.failed();
      if (!heatmap.enabled) return const OptionalFeatureResult.disabled();
      return OptionalFeatureResult.ok(heatmap);
    } on UnauthorizedException {
      return const OptionalFeatureResult.failed();
    } on AppException catch (e) {
      if (_isOptionalFeatureUnavailable(e)) {
        return const OptionalFeatureResult.disabled();
      }
      return const OptionalFeatureResult.failed();
    } catch (_) {
      return const OptionalFeatureResult.failed();
    }
  }

  /// Peak quests with today's progress.
  /// Never throws: returns `disabled` when the flag is off / route missing,
  /// `failed` on transient errors.
  Future<OptionalFeatureResult<DriverQuestList>> getDriverQuests() async {
    try {
      final res = await get(
        ApiConfig.driverQuestsEndpoint,
        timeout: const Duration(seconds: 15),
      );
      final list = DriverQuestList.fromJson(res);
      if (list == null) return const OptionalFeatureResult.failed();
      if (!list.enabled) return const OptionalFeatureResult.disabled();
      return OptionalFeatureResult.ok(list);
    } on UnauthorizedException {
      return const OptionalFeatureResult.failed();
    } on AppException catch (e) {
      if (_isOptionalFeatureUnavailable(e)) {
        return const OptionalFeatureResult.disabled();
      }
      return const OptionalFeatureResult.failed();
    } catch (_) {
      return const OptionalFeatureResult.failed();
    }
  }

  String _formatDateParam(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Get driver available orders.
  /// Prefers services available-requests (rides); falls back to legacy orders list.
  Future<List<Map<String, dynamic>>> getDriverAvailableOrders() async {
    try {
      final services = await getAvailableDeliveryRequests();
      if (services.rides.isNotEmpty) return services.rides;
      if (services.deliveries.isNotEmpty) return services.deliveries;
    } catch (_) {}
    try {
      final res = await get(ApiConfig.driverAvailableOrdersEndpoint);
      if (res == null) return [];
      if (res is List) {
        return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      if (res is Map && res['data'] != null) {
        final data = res['data'];
        if (data is List) {
          return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      }
      return [];
    } on ForbiddenException {
      rethrow;
    } catch (_) {
      return [];
    }
  }

  /// Get available delivery requests (GET /api/driver/services/available-requests).
  Future<AvailableDriverRequests> getAvailableDeliveryRequests() async {
    try {
      final res = await get(ApiConfig.driverServicesAvailableRequestsEndpoint);
      return AvailableDriverRequests.fromJson(res);
    } on ForbiddenException {
      rethrow;
    } on UnauthorizedException {
      rethrow;
    } catch (_) {
      return AvailableDriverRequests.empty;
    }
  }

  /// Active job recovery (GET /api/driver/services/current-status).
  Future<DriverCurrentStatus> getDriverCurrentStatus() async {
    final res = await get(
      ApiConfig.driverServicesCurrentStatusEndpoint,
      logTraffic: false,
    );
    return DriverCurrentStatus.fromJson(res);
  }

  /// Support/debug only (GET dispatch-diagnostic).
  Future<Map<String, dynamic>> getDeliveryDispatchDiagnostic(
    int deliveryId,
  ) async {
    final res = await get(
      ApiConfig.driverDeliveryDispatchDiagnosticEndpoint(deliveryId),
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Delivery detail for the authenticated driver (GET /api/driver/services/delivery/:id).
  Future<Map<String, dynamic>> getDeliveryDetail(int deliveryId) async {
    final res = await get(
      ApiConfig.driverDeliveryDetailEndpoint(deliveryId),
      logTraffic: false,
    );
    if (res is Map) {
      final delivery = res['delivery'];
      if (delivery is Map) {
        return Map<String, dynamic>.from(delivery);
      }
      return Map<String, dynamic>.from(res);
    }
    return <String, dynamic>{};
  }

  /// Accept a delivery request (POST /api/driver/services/delivery/:id/accept).
  Future<Map<String, dynamic>> acceptDeliveryRequest(int deliveryId) async {
    final res = await post(
      '/driver/services/delivery/$deliveryId/accept',
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Create a street-pickup order already assigned to this driver (status accepted).
  ///
  /// Retry with the same [idempotencyKey] / [clientReference] after timeouts —
  /// never mint a new key for an uncertain response.
  Future<Map<String, dynamic>> createStreetPickupOrder({
    required String customerPhone,
    required String deliveryLocation,
    required double deliveryLatitude,
    required double deliveryLongitude,
    required String idempotencyKey,
    String? pickupLocation,
    double? pickupLatitude,
    double? pickupLongitude,
    String? customerName,
    String? recipientPhone,
    String? recipientName,
    String? itemDescription,
    String? deliveryNotes,
    double? totalAmount,
    String paymentMethod = 'cash_on_delivery',
    String? clientReference,
  }) async {
    final body = <String, dynamic>{
      'customer_phone': customerPhone,
      // Someone else receives it: the delivery code is texted to them.
      if (recipientPhone != null && recipientPhone.trim().isNotEmpty)
        'recipient_phone': recipientPhone.trim(),
      if (recipientName != null && recipientName.trim().isNotEmpty)
        'recipient_name': recipientName.trim(),
      if (itemDescription != null && itemDescription.trim().isNotEmpty)
        'item_description': itemDescription.trim(),
      // This build has the receiver-code screen. Without this the server
      // never puts the order under the street pickup code.
      'supports_receiver_code': true,
      'delivery_location': deliveryLocation,
      'delivery_latitude': deliveryLatitude,
      'delivery_longitude': deliveryLongitude,
      'pickup_location':
          (pickupLocation != null && pickupLocation.trim().isNotEmpty)
              ? pickupLocation.trim()
              : 'Driver current location',
      'payment_method': paymentMethod,
      'client_reference': clientReference ?? idempotencyKey,
    };
    // Omitted, the server uses the rider's last known position.
    if (pickupLatitude != null && pickupLongitude != null) {
      body['pickup_latitude'] = pickupLatitude;
      body['pickup_longitude'] = pickupLongitude;
    }
    if (customerName != null && customerName.trim().isNotEmpty) {
      body['customer_name'] = customerName.trim();
    }
    if (deliveryNotes != null && deliveryNotes.trim().isNotEmpty) {
      body['delivery_notes'] = deliveryNotes.trim();
    }
    if (totalAmount != null) {
      body['total_amount'] = totalAmount;
    }
    final res = await post(
      ApiConfig.driverStreetPickupEndpoint,
      body: body,
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    if (res is Map<String, dynamic>) {
      final data = res['data'];
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return res;
    }
    if (res is Map) {
      final map = Map<String, dynamic>.from(res);
      final data = map['data'];
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return map;
    }
    return <String, dynamic>{};
  }

  /// Active assigned commerce orders (GET /driver/orders/active).
  Future<List<Map<String, dynamic>>> getActiveDriverOrders() async {
    final res = await get(ApiConfig.driverOrdersActiveEndpoint);
    if (res is Map) {
      final data = res['data'];
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    if (res is List) {
      return res
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  /// Start a street-pickup / commerce order (POST /driver/orders/{id}/start).
  ///
  /// [pickupPhoto]: the street-pickup item photo, sent as multipart
  /// `pickup_photo`. The response's `pickup_photo_saved` says whether it
  /// landed; the start itself never fails because of the photo.
  Future<Map<String, dynamic>> startDriverOrderById(
    int orderId, {
    File? pickupPhoto,
    double? latitude,
    double? longitude,
    bool itemConfirmed = false,
  }) async {
    if (pickupPhoto != null) {
      final token = await _secureStorage.getToken();
      final request = http.MultipartRequest(
        'POST',
        Uri.parse(
          '${AppConfig.baseUrl}${ApiConfig.driverOrderStartEndpoint(orderId)}',
        ),
      );
      request.headers['Accept'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      if (itemConfirmed) request.fields['item_confirmed'] = '1';
      if (latitude != null) request.fields['latitude'] = '$latitude';
      if (longitude != null) request.fields['longitude'] = '$longitude';
      request.files.add(
        await http.MultipartFile.fromPath('pickup_photo', pickupPhoto.path),
      );
      final res = await _sendMultipart(request);
      return res == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(res as Map);
    }
    final res = await post(
      ApiConfig.driverOrderStartEndpoint(orderId),
      body: <String, dynamic>{if (itemConfirmed) 'item_confirmed': true},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Complete a street-pickup / commerce order (POST /driver/orders/{id}/complete).
  /// `actualDistance` / `actualDuration` are optional and should normally be
  /// left out. The app used to pass the *estimate* here, which the backend
  /// then stored as the actual. The trip is measured server-side from the GPS
  /// trail now; this endpoint ignores both fields entirely.
  Future<Map<String, dynamic>> completeDriverOrderById({
    required int orderId,
    double? actualDistance,
    int? actualDuration,
    String? otp,
    double? completionLatitude,
    double? completionLongitude,
    double? completionAccuracy,
    String? completionCapturedAt,
    String? notes,
    String? signatureData,
    List<String>? photos,
    File? proofPhoto,
    String? customerUnavailableReason,
  }) async {
    final body = <String, dynamic>{};
    // The receiver cannot give the code: the server then needs the photo and
    // this reason instead, and records the override.
    final reason = customerUnavailableReason?.trim();
    if (reason != null && reason.isNotEmpty) {
      body['customer_unavailable_reason'] = reason;
    }
    if (actualDistance != null) body['actual_distance'] = actualDistance;
    if (actualDuration != null) body['actual_duration'] = actualDuration;
    if (otp != null && otp.isNotEmpty) {
      body['otp'] = otp;
      // The field the endpoint validates; `otp` is kept for older servers.
      body['delivery_otp'] = otp;
    }
    if (completionLatitude != null) {
      body['completion_latitude'] = completionLatitude;
    }
    if (completionLongitude != null) {
      body['completion_longitude'] = completionLongitude;
    }
    if (completionAccuracy != null) {
      body['completion_accuracy'] = completionAccuracy;
    }
    if (completionCapturedAt != null && completionCapturedAt.isNotEmpty) {
      body['completion_captured_at'] = completionCapturedAt;
    }
    if (notes != null && notes.isNotEmpty) body['notes'] = notes;
    if (signatureData != null && signatureData.isNotEmpty) {
      body['signature_data'] = signatureData;
    }
    if (photos != null && photos.isNotEmpty) body['photos'] = photos;

    // The drop-off photo (`delivery.require_photo_proof`, 422
    // DELIVERY_PROOF_REQUIRED without it). Multipart only when there is a
    // file, so a completion without one stays the plain JSON POST.
    if (proofPhoto != null) {
      final token = await _secureStorage.getToken();
      final request = http.MultipartRequest(
        'POST',
        Uri.parse(
          '${AppConfig.baseUrl}${ApiConfig.driverOrderCompleteEndpoint(orderId)}',
        ),
      );
      request.headers['Accept'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      body.forEach((key, value) {
        if (value is List) {
          for (var i = 0; i < value.length; i++) {
            request.fields['$key[$i]'] = '${value[i]}';
          }
        } else {
          request.fields[key] = '$value';
        }
      });
      request.files.add(
        await http.MultipartFile.fromPath('delivery_proof', proofPhoto.path),
      );
      final res = await _sendMultipart(request);
      return res == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(res as Map);
    }

    final res = await post(
      ApiConfig.driverOrderCompleteEndpoint(orderId),
      body: body,
      // The body can carry the receiver's delivery code.
      logTraffic: false,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Cancel a street-pickup / commerce order (POST /driver/orders/{id}/cancel).
  ///
  /// A street pickup is cancelled outright with [reason] (a
  /// StreetPickupCancelReason code) and an optional [note]; other orders
  /// ignore both.
  Future<Map<String, dynamic>> cancelDriverOrderById(
    int orderId, {
    String? reason,
    String? note,
  }) async {
    final body = <String, dynamic>{};
    if (reason != null && reason.isNotEmpty) body['reason'] = reason;
    if (note != null && note.trim().isNotEmpty) body['note'] = note.trim();
    final res = await post(
      ApiConfig.driverOrderCancelEndpoint(orderId),
      body: body,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Price, distance, ETA and wallet check for a street pickup. Pickup
  /// coordinates are optional: omitted, the server uses the rider's position.
  Future<StreetPickupQuote> quoteStreetPickup({
    required double deliveryLatitude,
    required double deliveryLongitude,
    double? pickupLatitude,
    double? pickupLongitude,
    String? pickupLocation,
  }) async {
    final body = <String, dynamic>{
      'delivery_latitude': deliveryLatitude,
      'delivery_longitude': deliveryLongitude,
    };
    if (pickupLatitude != null && pickupLongitude != null) {
      body['pickup_latitude'] = pickupLatitude;
      body['pickup_longitude'] = pickupLongitude;
    }
    if (pickupLocation != null && pickupLocation.trim().isNotEmpty) {
      body['pickup_location'] = pickupLocation.trim();
    }
    final res = await post(
      ApiConfig.driverStreetPickupQuoteEndpoint,
      body: body,
      logTraffic: false,
    );
    final quote = StreetPickupQuote.fromJson(res);
    if (quote == null) {
      throw AppException('Could not price this trip. Try again.');
    }
    return quote;
  }

  /// Address search with coordinates (GET /driver/places/search).
  Future<List<PlaceResult>> searchPlaces(
    String query, {
    double? biasLatitude,
    double? biasLongitude,
  }) async {
    final params = <String, dynamic>{'q': query};
    if (biasLatitude != null && biasLongitude != null) {
      params['lat'] = biasLatitude;
      params['lng'] = biasLongitude;
    }
    final res = await get(
      ApiConfig.driverPlacesSearchEndpoint,
      queryParams: params,
      logTraffic: false,
    );
    return PlaceResult.listFrom(res);
  }

  /// Readable address for a map pin, or null when none is known.
  Future<String?> reversePlace(double latitude, double longitude) async {
    final res = await get(
      ApiConfig.driverPlacesReverseEndpoint,
      queryParams: {'lat': latitude, 'lng': longitude},
      logTraffic: false,
    );
    final data = JsonParse.toMap(JsonParse.toMap(res)?['data']);
    final address = data?['address']?.toString().trim();
    if (address != null && address.isNotEmpty) return address;
    final name = data?['name']?.toString().trim();
    return name != null && name.isNotEmpty ? name : null;
  }

  /// Quote fare/distance for a courier delivery (POST /services/delivery/estimate).
  Future<DeliveryEstimate> estimateDelivery({
    required double pickupLatitude,
    required double pickupLongitude,
    required double dropoffLatitude,
    required double dropoffLongitude,
    String packageType = 'other',
    double packageWeight = 1.0,
    String vehicleType = 'motorbike',
    String serviceType = 'same_day',
    String? pickupLocation,
  }) async {
    final body = <String, dynamic>{
      'package_type': packageType,
      'package_weight': packageWeight,
      'pickup_latitude': pickupLatitude,
      'pickup_longitude': pickupLongitude,
      'dropoff_latitude': dropoffLatitude,
      'dropoff_longitude': dropoffLongitude,
      'vehicle_type': DeliveryEstimate.normalizeVehicleType(vehicleType),
      'service_type': serviceType,
    };
    if (pickupLocation != null && pickupLocation.trim().isNotEmpty) {
      body['pickup_location'] = pickupLocation.trim();
    }

    final res = await post(ApiConfig.deliveryEstimateEndpoint, body: body);
    final estimate = DeliveryEstimate.fromResponse(res);
    if (estimate == null) {
      throw AppException('Could not calculate delivery estimate.');
    }
    return estimate;
  }

  /// Accept a ride request (POST /api/driver/services/ride/:id/accept).
  Future<Map<String, dynamic>> acceptRideRequest(int rideId) async {
    final res = await post(
      ApiConfig.driverRideAcceptEndpoint(rideId),
      body: <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Start a ride (POST /api/driver/services/ride/start).
  Future<Map<String, dynamic>> startRideRequest(int rideId) async {
    final res = await post(
      ApiConfig.driverRideStartEndpoint,
      body: {'ride_id': rideId},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Complete a ride (POST /api/driver/services/ride/complete).
  Future<Map<String, dynamic>> completeRideRequest(int rideId) async {
    final res = await post(
      ApiConfig.driverRideCompleteEndpoint,
      body: {'ride_id': rideId},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Cancel an active ride (POST /api/driver/services/ride/cancel).
  Future<Map<String, dynamic>> cancelRideRequest(
    int rideId, {
    String reason = 'Cancelled by driver',
  }) async {
    final res = await post(
      ApiConfig.driverRideCancelEndpoint,
      body: <String, dynamic>{
        'ride_id': rideId,
        'cancellation_reason': reason,
        'cancelled_by': 'driver',
      },
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Decline a ride offer (before accept).
  Future<Map<String, dynamic>> declineRideRequest(int rideId) async {
    final res = await post(
      ApiConfig.driverRideDeclineEndpoint(rideId),
      body: <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Arrive at pickup (POST .../delivery/{id}/arrive-pickup).
  Future<Map<String, dynamic>> arriveAtPickup({
    required int deliveryId,
    required double latitude,
    required double longitude,
  }) async {
    final res = await post(
      ApiConfig.driverDeliveryArrivePickupEndpoint(deliveryId),
      body: {
        'delivery_id': deliveryId,
        'current_latitude': latitude,
        'current_longitude': longitude,
      },
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Start a delivery trip (POST /api/driver/services/delivery/start).
  /// [pickupCashCollected]: Phase 11 "sender pays cash at pickup" parcels
  /// need the courier to confirm the cash was received.
  Future<Map<String, dynamic>> startDeliveryRequest(
    int deliveryId, {
    bool pickupCashCollected = false,
  }) async {
    final res = await post(
      '/driver/services/delivery/start',
      body: {
        'delivery_id': deliveryId,
        if (pickupCashCollected) 'pickup_cash_collected': true,
      },
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Collect drop-off payment after OTP (settlement-v2).
  Future<CollectionPaymentResult> collectDeliveryPayment({
    required int deliveryId,
    required String collectionMethod,
    Map<String, dynamic>? paymentDetails,
    String? paymentPhone,
    String? idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'collection_method': collectionMethod,
    };
    if (paymentDetails != null && paymentDetails.isNotEmpty) {
      body['payment_details'] = paymentDetails;
    }
    final phone = paymentPhone?.trim().isNotEmpty == true
        ? paymentPhone!.trim()
        : paymentDetails?['phone']?.toString();
    if (phone != null && phone.isNotEmpty) {
      body['payment_phone'] = phone;
    }
    final headers = <String, String>{};
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }
    final res = await post(
      ApiConfig.driverDeliveryCollectPaymentEndpoint(deliveryId),
      body: body,
      timeout: _paymentRequestTimeout,
      extraHeaders: headers.isEmpty ? null : headers,
      logResponseRaw: _logQpayResponseRaw,
    );
    return CollectionPaymentResult.fromJson(res);
  }

  /// Poll electronic collection status for a delivery.
  Future<CollectionPaymentResult> getDeliveryCollectionPaymentStatus(
    int deliveryId, {
    String? paymentReference,
  }) async {
    final query = <String, dynamic>{};
    if (paymentReference != null && paymentReference.isNotEmpty) {
      query['payment_reference'] = paymentReference;
    }
    final res = await get(
      ApiConfig.driverDeliveryCollectionPaymentStatusEndpoint(deliveryId),
      queryParams: query.isEmpty ? null : query,
      logResponseRaw: _logQpayResponseRaw,
    );
    return CollectionPaymentResult.fromJson(res);
  }

  /// Complete a delivery (POST /api/driver/services/delivery/complete).
  /// `actualDistance` / `actualDuration` are optional and should normally be
  /// left out. The app used to pass the *estimate* here and the backend stored
  /// it as the actual; the trip is now measured server-side from the GPS
  /// trail. Anything passed is kept for comparison only, never stored.
  Future<Map<String, dynamic>> completeDeliveryRequest({
    required int deliveryId,
    double? actualDistance,
    int? actualDuration,
    String? otp,
    double? completionLatitude,
    double? completionLongitude,
    double? completionAccuracy,
    String? completionCapturedAt,
    String? notes,
    String? signatureData,
    List<String>? photos,
  }) async {
    final body = <String, dynamic>{'delivery_id': deliveryId};
    if (actualDistance != null) body['actual_distance'] = actualDistance;
    if (actualDuration != null) body['actual_duration'] = actualDuration;
    if (otp != null && otp.isNotEmpty) body['otp'] = otp;
    if (completionLatitude != null) {
      body['completion_latitude'] = completionLatitude;
    }
    if (completionLongitude != null) {
      body['completion_longitude'] = completionLongitude;
    }
    if (completionAccuracy != null) {
      body['completion_accuracy'] = completionAccuracy;
    }
    if (completionCapturedAt != null && completionCapturedAt.isNotEmpty) {
      body['completion_captured_at'] = completionCapturedAt;
    }
    if (notes != null && notes.isNotEmpty) body['notes'] = notes;
    if (signatureData != null && signatureData.isNotEmpty) {
      body['signature_data'] = signatureData;
    }
    if (photos != null && photos.isNotEmpty) body['photos'] = photos;
    final res = await post('/driver/services/delivery/complete', body: body);
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Fetch the assigned driver's protected HudHud Express handoff state.
  /// Traffic logging is disabled because a pending response may contain the OTP.
  Future<BranchHandoff> getBranchHandoff(int deliveryId) async {
    final res = await get(
      ApiConfig.driverDeliveryBranchHandoffEndpoint(deliveryId),
      logTraffic: false,
    );
    final payload = res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);

    return BranchHandoff.fromResponse(payload);
  }

  /// Resend the existing branch-handoff OTP SMS to the assigned driver.
  /// The server response never contains the OTP or driver phone.
  Future<BranchHandoffSmsResult> resendBranchHandoffSms(int deliveryId) async {
    final res = await post(
      ApiConfig.driverDeliveryBranchHandoffResendSmsEndpoint(deliveryId),
      body: <String, dynamic>{},
      logTraffic: false,
    );
    final payload = res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);

    return BranchHandoffSmsResult.fromJson(payload);
  }

  /// Resend delivery OTP to customer (POST /api/driver/services/delivery/:id/resend-otp).
  Future<Map<String, dynamic>> resendDeliveryOtp(int deliveryId) async {
    final res = await post(
      '/driver/services/delivery/$deliveryId/resend-otp',
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Phase 10 parcel extras for the assigned courier
  /// (GET /api/driver/parcels/:id). Never contains the handover code.
  Future<Map<String, dynamic>> getParcelExtras(int deliveryId) async {
    final res = await get('/driver/parcels/$deliveryId');
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Upload a private proof photo (POST /api/driver/parcels/:id/proof,
  /// multipart: photo, kind = pickup | delivery | return).
  Future<Map<String, dynamic>> uploadParcelProof({
    required int deliveryId,
    required File file,
    required String kind,
    double? latitude,
    double? longitude,
    int? stop,
  }) async {
    final token = await _secureStorage.getToken();
    final url = Uri.parse('${AppConfig.baseUrl}/driver/parcels/$deliveryId/proof');
    final request = http.MultipartRequest('POST', url);
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    request.fields['kind'] = kind;
    if (latitude != null) request.fields['latitude'] = latitude.toString();
    if (longitude != null) request.fields['longitude'] = longitude.toString();
    if (stop != null) request.fields['stop'] = stop.toString();
    request.files.add(await http.MultipartFile.fromPath('photo', file.path));
    final res = await _sendMultipart(request);
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Delivery failed at drop-off; the parcel goes back to the sender
  /// (POST /api/driver/parcels/:id/fail).
  Future<Map<String, dynamic>> failParcelDelivery(
    int deliveryId, {
    required String reason,
    String? note,
  }) async {
    final res = await post(
      '/driver/parcels/$deliveryId/fail',
      body: <String, dynamic>{
        'reason': reason,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Phase 11 multi-stop parcels: actions on one drop-off, in order
  /// (POST /api/driver/parcels/:id/stops/:sequence/{arrive|handover|complete|fail}).
  Future<Map<String, dynamic>> parcelStopAction(
    int deliveryId,
    int sequence,
    String action, {
    Map<String, dynamic>? body,
  }) async {
    final res = await post(
      '/driver/parcels/$deliveryId/stops/$sequence/$action',
      body: body ?? <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Failed parcel handed back to the sender (POST /api/driver/parcels/:id/returned).
  Future<Map<String, dynamic>> markParcelReturned(int deliveryId) async {
    final res = await post(
      '/driver/parcels/$deliveryId/returned',
      body: <String, dynamic>{},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Verify delivery OTP (POST /api/driver/services/delivery/:id/verify-otp).
  Future<Map<String, dynamic>> verifyDeliveryOtp(int deliveryId, String otp) async {
    final res = await post(
      '/driver/services/delivery/$deliveryId/verify-otp',
      body: {'otp': otp},
    );
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

  /// Cancel an active delivery (POST /api/driver/services/delivery/cancel).
  /// The API requires `cancellation_reason`; after pickup it may answer
  /// POST_PICKUP_EXCEPTION_REQUIRES_SUPPORT.
  Future<Map<String, dynamic>> cancelDeliveryRequest(
    int deliveryId, {
    String reason = 'Cancelled by driver',
  }) async {
    final res = await post(
      ApiConfig.driverDeliveryCancelEndpoint,
      body: <String, dynamic>{
        'delivery_id': deliveryId,
        'cancellation_reason': reason,
        'cancelled_by': 'driver',
      },
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Decline a delivery offer before accept.
  Future<Map<String, dynamic>> declineDeliveryRequest(int deliveryId) async {
    final res = await post(
      ApiConfig.driverDeliveryDeclineEndpoint(deliveryId),
      body: <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Food / gift orders assigned to this driver
  /// (GET /api/driver/orders/active).
  Future<List<DriverFoodOrder>> getActiveFoodOrders() async {
    final res = await get(
      ApiConfig.driverActiveOrdersEndpoint,
      logTraffic: false,
    );
    return DriverFoodOrder.listFromResponse(res);
  }

  /// Legacy food list (GET /api/driver/orders/available): ready orders in
  /// the rider's city and radius, empty while offline. 403
  /// DRIVER_CITY_MISMATCH / application gates are rethrown.
  Future<List<AvailableFoodOrder>> getAvailableFoodOrders() async {
    final res = await get(
      ApiConfig.driverAvailableOrdersEndpoint,
      logTraffic: false,
    );
    return AvailableFoodOrder.listFromResponse(res);
  }

  /// Legacy food accept (POST /api/driver/orders/:id/accept). The response
  /// carries `order` (GET /driver/orders/active shape). The pickup code is
  /// checked at start; [pickupOtp] is optional (verified early if sent).
  /// Logging is off so a code never leaks.
  Future<Map<String, dynamic>> acceptFoodOrder(
    int orderId, {
    String? pickupOtp,
  }) async {
    final code = pickupOtp?.trim();
    final res = await post(
      ApiConfig.driverOrderAcceptEndpoint(orderId),
      body: <String, dynamic>{
        if (code != null && code.isNotEmpty) 'pickup_otp': code,
      },
      logTraffic: false,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// The rider is at the restaurant (`pickup`) or at the customer
  /// (`dropoff`): POST /api/driver/orders/:id/arrived-pickup|dropoff. The
  /// restaurant / customer is told. Safe to repeat.
  Future<Map<String, dynamic>> arriveFoodOrder(int orderId, String stop) async {
    final res = await post(
      ApiConfig.driverOrderArrivedEndpoint(orderId, stop),
      body: const <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Nobody came to the door 10 minutes after "I'm at the customer"
  /// (POST /api/driver/orders/:id/no-show). 409 NO_SHOW_TOO_EARLY before.
  Future<Map<String, dynamic>> reportFoodNoShow(int orderId) async {
    final res = await post(
      ApiConfig.driverOrderNoShowEndpoint(orderId),
      body: const <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Picked up at the restaurant (POST /api/driver/orders/:id/start).
  ///
  /// [pickupOtp] is the restaurant's 4-digit pickup code, needed when a
  /// system-dispatched order says `pickup_otp_required` (otherwise 422
  /// INVALID_PICKUP_OTP). Traffic logging is off so the code is never logged.
  Future<Map<String, dynamic>> startFoodOrder(
    int orderId, {
    String? pickupOtp,
  }) async {
    final code = pickupOtp?.trim();
    final res = await post(
      ApiConfig.driverOrderStartEndpoint(orderId),
      body: <String, dynamic>{
        if (code != null && code.isNotEmpty) 'pickup_otp': code,
      },
      logTraffic: false,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Pay the store at pickup (POST /api/driver/orders/:id/pickup-payment).
  ///
  /// The money leaves this rider's wallet and is held in the store's until the
  /// delivery completes. Safe to repeat: the server keeps one settlement per
  /// order, which matters because this app retries on a dropped connection.
  ///
  /// Returns the server's `data` map. On a balance that does not reach, the
  /// API answers 422 and the thrown AppException carries the message to show.
  Future<Map<String, dynamic>> payStoreAtPickup(int orderId) async {
    final res = await post(
      ApiConfig.driverOrderPickupPaymentEndpoint(orderId),
      body: const <String, dynamic>{},
    );
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
    return <String, dynamic>{};
  }

  /// Ask for the return code (POST /api/driver/orders/:id/return-code).
  ///
  /// This one DOES return the digits, unlike the delivery handover code. The
  /// rider reads them to the store and the STORE enters them, because the
  /// reversal takes money out of the store's wallet and the party that loses
  /// money has to be the one who acts.
  ///
  /// Traffic logging is off: the code authorises money leaving a wallet.
  Future<Map<String, dynamic>> requestReturnCode(int orderId) async {
    final res = await post(
      ApiConfig.driverOrderReturnCodeEndpoint(orderId),
      body: const <String, dynamic>{},
      logTraffic: false,
    );
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
    return <String, dynamic>{};
  }

  /// Delivered (POST /api/driver/orders/:id/complete).
  ///
  /// For a gift with `gifting.require_delivery_otp` on, [deliveryOtp] is the
  /// recipient's 4-digit code; without it the API answers 422
  /// INVALID_DELIVERY_OTP, and 429 DELIVERY_OTP_LOCKED after 5 wrong codes.
  /// Traffic logging is off so the code never reaches the logs.
  Future<Map<String, dynamic>> completeFoodOrder(
    int orderId, {
    String? deliveryOtp,
    File? proofPhoto,
    String? customerUnavailableReason,
  }) async {
    final code = deliveryOtp?.trim();
    final reason = customerUnavailableReason?.trim();

    // Multipart only when there is a file, so an ordinary completion stays
    // the plain JSON POST it has always been and old behaviour is untouched.
    if (proofPhoto != null) {
      final token = await _secureStorage.getToken();
      final url = Uri.parse(
        '${AppConfig.baseUrl}${ApiConfig.driverOrderCompleteEndpoint(orderId)}',
      );
      final request = http.MultipartRequest('POST', url);
      request.headers['Accept'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      if (code != null && code.isNotEmpty) {
        request.fields['delivery_otp'] = code;
      }
      if (reason != null && reason.isNotEmpty) {
        request.fields['customer_unavailable_reason'] = reason;
      }
      request.files.add(
        await http.MultipartFile.fromPath('delivery_proof', proofPhoto.path),
      );
      final res = await _sendMultipart(request);
      return res == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(res as Map);
    }

    final res = await post(
      ApiConfig.driverOrderCompleteEndpoint(orderId),
      body: <String, dynamic>{
        if (code != null && code.isNotEmpty) 'delivery_otp': code,
        if (reason != null && reason.isNotEmpty)
          'customer_unavailable_reason': reason,
      },
      logTraffic: false,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Ask the server to issue the customer's 4-digit handover code
  /// (POST /driver/orders/:id/delivery-code).
  ///
  /// THE CODE IS NOT IN THE RESPONSE, by design. The customer sees it in their
  /// own app and reads it out; if this app received the digits the rider could
  /// complete a delivery without meeting anyone. Returns only how long it is
  /// good for.
  ///
  /// Error codes: GIFT_CODE_IN_PLAY (409, the recipient already has a code
  /// that was sent to them), DELIVERY_CODE_THROTTLED (429),
  /// ALREADY_DELIVERED (409), NOT_YOUR_DELIVERY (403).
  Future<Map<String, dynamic>> requestDeliveryCode(int orderId) async {
    final res = await post(
      ApiConfig.driverOrderDeliveryCodeEndpoint(orderId),
      body: const <String, dynamic>{},
      logTraffic: false,
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// The food-order offer currently open for this rider, if any
  /// (GET /api/driver/dispatch/offers/current). Polled while the app is in
  /// the foreground; the FCM push `food_dispatch_offer` triggers an
  /// immediate poll.
  Future<FoodDispatchPoll> getCurrentFoodDispatchOffer() async {
    final res = await get(
      ApiConfig.driverCurrentDispatchOfferEndpoint,
      logTraffic: false,
    );
    return FoodDispatchPoll.fromResponse(res, receivedAt: DateTime.now());
  }

  /// Accept an offer (POST /api/driver/dispatch/offers/:id/accept). The
  /// response carries `order` in the GET /driver/orders/active shape.
  Future<Map<String, dynamic>> acceptFoodDispatchOffer(int offerId) async {
    final res = await post(
      ApiConfig.driverDispatchOfferAcceptEndpoint(offerId),
      body: <String, dynamic>{},
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// Decline an offer; the system offers the order to the next rider.
  Future<Map<String, dynamic>> declineFoodDispatchOffer(
    int offerId, {
    String? reason,
  }) async {
    final res = await post(
      ApiConfig.driverDispatchOfferDeclineEndpoint(offerId),
      body: <String, dynamic>{
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
    return res == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(res as Map);
  }

  /// @Deprecated Prefer [acceptDeliveryRequest] / [acceptRideRequest].
  Future<Map<String, dynamic>> acceptDriverOrder(int orderId) async {
    return acceptRideRequest(orderId);
  }

  /// @Deprecated Prefer [startDeliveryRequest] / [startRideRequest].
  Future<Map<String, dynamic>> startDriverOrder(int orderId) async {
    return startRideRequest(orderId);
  }

  /// @Deprecated Prefer [completeDeliveryRequest] / [completeRideRequest].
  Future<Map<String, dynamic>> completeDriverOrder(int orderId) async {
    return completeRideRequest(orderId);
  }

  /// @Deprecated Prefer [cancelDeliveryRequest] / [cancelRideRequest].
  Future<Map<String, dynamic>> cancelDriverOrder(int orderId) async {
    return cancelDeliveryRequest(orderId);
  }

  /// Upload a driver profile document (POST /api/driver/profile/documents).
  /// form-data: document_type, document (file), description.
  Future<Map<String, dynamic>> uploadDriverDocument({
    required File file,
    required String documentType,
    required String description,
  }) async {
    final token = await _secureStorage.getToken();
    final url = Uri.parse('${AppConfig.baseUrl}${ApiConfig.driverProfileDocumentsEndpoint}');
    final request = http.MultipartRequest('POST', url);
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    request.fields['document_type'] = documentType;
    request.fields['description'] = description;
    request.files.add(await http.MultipartFile.fromPath('document', file.path));
    final res = await _sendMultipart(request);
    return res == null ? <String, dynamic>{} : Map<String, dynamic>.from(res as Map);
  }

 /// Update driver availability (POST /api/driver/availability).
  /// Body: { "is_available": true/false, "reason": "..." }.
  /// Returns response with "message" on success.
  Future<Map<String, dynamic>> updateDriverAvailability({
    required bool isAvailable,
    required String reason,
  }) async {
    final res = await post(
      ApiConfig.driverAvailabilityEndpoint,
      body: {
        'is_available': isAvailable,
        'reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  /// Update driver location (POST /api/driver/location).
  /// 409 with `stale: true` is non-fatal and returned rather than thrown.
  Future<LocationUpdateResult> updateDriverLocation({
    required double latitude,
    required double longitude,
    double? accuracy,
    double? speed,
    int? heading,
    double? altitude,
    String? recordedAt,
    String? source,
  }) async {
    final token = await _secureStorage.getToken();
    if (token == null || token.isEmpty) {
      return const LocationUpdateResult(
        message: 'Skipped: no authenticated session',
        skipped: true,
      );
    }
    final body = LocationUpdatePayload.build(
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      speed: speed,
      heading: heading,
      altitude: altitude,
      recordedAt: recordedAt,
      source: source ?? 'fused',
    );
    Future<dynamic> postLocation(String endpoint) {
      return post(
        endpoint,
        body: body,
        acceptStaleLocation409: true,
        logTraffic: false,
      );
    }

    dynamic res;
    if (_useLegacyDriverLocationEndpoint) {
      res = await postLocation(ApiConfig.driverUpdateLocationEndpoint);
    } else {
      try {
        res = await postLocation(ApiConfig.driverLocationEndpoint);
      } on NotFoundException {
        _useLegacyDriverLocationEndpoint = true;
        res = await postLocation(ApiConfig.driverUpdateLocationEndpoint);
      }
    }
    if (res is Map<String, dynamic>) {
      return LocationUpdateResult.fromJson(res);
    }
    if (res is Map) {
      return LocationUpdateResult.fromJson(Map<String, dynamic>.from(res));
    }
    return const LocationUpdateResult(message: 'Location updated successfully.');
  }

  /// Update idle-driver location (POST /api/driver/driver/location).
  /// Body: latitude, longitude, order_id (optional).
  /// Skips the request when there is no authenticated session.
  Future<Map<String, dynamic>> updateDriverDriverLocation({
    required double latitude,
    required double longitude,
    int? orderId,
  }) async {
    final token = await _secureStorage.getToken();
    if (token == null || token.isEmpty) {
      return {'message': 'Skipped: no authenticated session'};
    }
    final body = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
    };
    if (orderId != null) body['order_id'] = orderId;
    final res = await post(
      ApiConfig.driverDriverLocationEndpoint,
      body: body,
      logTraffic: false,
    );
    return Map<String, dynamic>.from(res as Map);
  }

  // Driver Registration Methods
  static Future<DriverRegistrationResult> registerDriver(
    DriverRegistrationData registration,
  ) async {
    final logger = AppLogger();
    final stopwatch = Stopwatch()..start();
    const sensitiveFields = {'password', 'password_confirmation', 'device_token'};

    try {
      final profilePicture = await compressProfilePhoto(registration.profilePicture);

      final request = http.MultipartRequest(
        'POST',
        Uri.parse(ApiConfig.driverRegisterUrl),
      );
      request.headers['Accept'] = 'application/json';
      request.fields.addAll(registration.toMultipartFields());
      request.files.add(
        await http.MultipartFile.fromPath(
          'profile_picture',
          profilePicture.path,
        ),
      );

      final logBody = <String, dynamic>{
        for (final entry in request.fields.entries)
          if (!sensitiveFields.contains(entry.key)) entry.key: entry.value,
        'profile_picture': profilePicture.path,
      };

      logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.driverRegisterUrl,
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'multipart/form-data',
        },
        body: logBody,
      );

      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);
      stopwatch.stop();

      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (_) {
        responseData = <String, dynamic>{};
      }

      logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.driverRegisterUrl,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        return DriverRegistrationResult.success(
          data: responseData,
          message: _registrationMessage(
            responseData,
            'Driver registered successfully.',
          ),
        );
      }

      if (response.statusCode == 422) {
        return DriverRegistrationResult.validationErrors(
          fieldErrors: DriverRegistrationResult.parseFieldErrors(responseData),
          message: _registrationMessage(responseData, 'Validation failed.'),
        );
      }

      if (response.statusCode == 429) {
        return DriverRegistrationResult.rateLimited(
          message: _registrationMessage(
            responseData,
            'Too many registration attempts. Please wait a moment and try again.',
          ),
        );
      }

      if (response.statusCode == 503) {
        return DriverRegistrationResult.unavailable(
          message: _registrationMessage(
            responseData,
            'Driver registration is temporarily unavailable. Please try again.',
          ),
        );
      }

      if (response.statusCode == 413) {
        return DriverRegistrationResult.failure(
          statusCode: 413,
          message:
              'The profile photo is too large. Please choose a smaller image and try again.',
        );
      }

      return DriverRegistrationResult.failure(
        statusCode: response.statusCode,
        message: _registrationMessage(responseData, 'Registration failed.'),
      );
    } on StateError catch (e) {
      stopwatch.stop();
      return DriverRegistrationResult.failure(message: e.message);
    } catch (e, stackTrace) {
      stopwatch.stop();

      logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.driverRegisterUrl,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );

      return DriverRegistrationResult.failure(
        message: 'Network error: ${e.toString()}',
      );
    }
  }

  static String _registrationMessage(dynamic responseData, String fallback) {
    if (responseData is Map) {
      final message = responseData['message']?.toString().trim();
      if (message != null &&
          message.isNotEmpty &&
          !looksLikeHtml(message)) {
        return message;
      }
      final errors = responseData['errors'];
      if (errors is Map && errors.isNotEmpty) {
        final first = errors.values.first;
        if (first is List && first.isNotEmpty) return first.first.toString();
        if (first != null) return first.toString();
      }
    }
    return fallback;
  }

  static Future<Map<String, dynamic>> registerHandyman({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String passwordConfirmation,
    required List<String> skills,
    required String serviceType,
    required double hourlyRate,
    required int experienceYears,
    required int serviceRadius,
    required String address,
    required double latitude,
    required double longitude,
    required String bio,
    String? deviceToken,
  }) async {
    final logger = AppLogger();
    final stopwatch = Stopwatch()..start();

    try {
      final body = <String, dynamic>{
        'name': name,
        'email': email,
        'phone': EthiopianPhoneNumber.normalizeOrOriginal(phone),
        'password': password,
        'password_confirmation': passwordConfirmation,
        'skills': skills,
        'service_type': serviceType,
        'hourly_rate': hourlyRate,
        'experience_years': experienceYears,
        'service_radius': serviceRadius,
        'address': address,
        'latitude': latitude,
        'longitude': longitude,
        'bio': bio,
      };
      if (deviceToken != null && deviceToken.isNotEmpty) {
        body['device_token'] = deviceToken;
      }

      logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.handymanRegisterUrl,
        headers: ApiConfig.defaultHeaders,
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.handymanRegisterUrl),
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode(body),
      );

      stopwatch.stop();
      final responseData = jsonDecode(response.body);

      logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.handymanRegisterUrl,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {
          'success': true,
          'data': responseData,
          'message': responseData['message'] ?? 'Handyman registration successful',
        };
      } else {
        return {
          'success': false,
          'data': responseData,
          'message': responseData['message'] ?? 'Handyman registration failed',
        };
      }
    } catch (e, stackTrace) {
      stopwatch.stop();

      logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.handymanRegisterUrl,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );

      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  static Future<Map<String, dynamic>> loginDriver({
    required String email,
    required String password,
    String? deviceToken,
    String? fcmToken,
    String? deviceType,
    String? deviceId,
    String? appVersion,
    String? osVersion,
  }) async {
    final logger = AppLogger();
    final secureStorage = SecureStorageService();
    final stopwatch = Stopwatch()..start();
    
    try {
      final identifier =
          EthiopianPhoneNumber.normalizeIdentifier(email) ?? email;
      final isPhone = !identifier.contains('@');
      final body = <String, dynamic>{
        'password': password,
        if (isPhone) 'phone': identifier else 'email': identifier,
        // Keep email for backends that still expect it for phone logins.
        if (isPhone) 'email': identifier,
      };
      final token = (fcmToken != null && fcmToken.isNotEmpty)
          ? fcmToken
          : deviceToken;
      if (token != null && token.isNotEmpty) {
        body['fcm_token'] = token;
        body['device_token'] = token;
      }

      final deviceMeta = await DeviceUtils.loginDeviceMetadata(
        appVersion: appVersion,
      );
      body.addAll({
        'device_type': deviceType ?? deviceMeta['device_type'] ?? 'android',
        'app_version': appVersion ?? deviceMeta['app_version'] ?? '1.0.0',
        if ((osVersion ?? deviceMeta['os_version']) != null)
          'os_version': osVersion ?? deviceMeta['os_version'],
        if ((deviceId ?? deviceMeta['device_id']) != null)
          'device_id': deviceId ?? deviceMeta['device_id'],
      });

      // Log API request
      logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.loginUrl,
        headers: ApiConfig.defaultHeaders,
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.loginUrl),
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode(body),
      );

      stopwatch.stop();
      final responseData = jsonDecode(response.body);

      // Log API response
      logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.loginUrl,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200) {
        // Store token and user data securely
        if (responseData['token'] != null) {
          await secureStorage.saveToken(responseData['token']);
          // Access tokens are never logged.
        } else {
          // Missing tokens are handled by the caller.
        }
        
        if (responseData['user'] != null) {
          final userData = Map<String, dynamic>.from(
            responseData['user'] as Map,
          );
          await persistLoginUser(userData, secureStorage: secureStorage);

          // POST /api/login now returns the same `driver` block as phone
          // verify. Present means the backend says this account has a rider
          // identity; absent means it does not. Recorded either way.
          final driverBlock = responseData['driver'];
          await secureStorage.saveIsRider(driverBlock is Map);

          final applicationStatus =
              ApplicationStatus.fromDriverBlock(
                    driverBlock is Map
                        ? Map<String, dynamic>.from(driverBlock)
                        : null,
                  ) ??
                  ApplicationStatus.fromLoginResponse(responseData);
          if (applicationStatus != null) {
            await secureStorage.saveApplicationStatus(applicationStatus);
          }
          await secureStorage.saveStatusReason(
            ApplicationStatus.reasonFrom(responseData),
          );

          // Profile data is never logged from a production login response.
        } else {
          // Missing user data is handled by the caller.
        }
        
        // Store permissions
        if (responseData['permissions'] != null) {
          await secureStorage.saveUserPermissions(jsonEncode(responseData['permissions']));
          // Permissions are stored without logging their contents.
        } else {
          // Permissions are optional for the login contract.
        }
        
        return {
          'success': true,
          'data': responseData,
          'message': responseData['message'] ?? 'Login successful',
        };
      } else {
        return {
          'success': false,
          'data': responseData,
          'message': responseData['message'] ?? 'Login failed',
        };
      }
    } catch (e, stackTrace) {
      stopwatch.stop();
      
      // Log API error
      logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.loginUrl,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );
      
      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // Send email verification code method
  Future<Map<String, dynamic>> sendEmailVerificationCode(String email) async {
    final Stopwatch stopwatch = Stopwatch()..start();

    try {
      final body = {
        'email': email,
      };

      // Log API request
      _logger.logApiRequest(
        method: 'POST',
        endpoint: 'https://hudapi.mbitrix.com/api/send-email-verification',
        headers: await _getHeaders(),
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.sendEmailVerificationUrl),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      stopwatch.stop();

      // Parse response
      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (e) {
        responseData = <String, dynamic>{};
      }

      // Log API response
      _logger.logApiResponse(
        method: 'POST',
        endpoint: '/api/send-email-verification',
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200) {
        return {
          'success': true,
          'data': responseData,
          'message': responseData['message'] ?? 'Verification code sent successfully',
        };
      } else {
        return {
          'success': false,
          'data': responseData,
          'message': responseData['message'] ?? 'Failed to send verification code',
        };
      }
    } catch (e, stackTrace) {
      stopwatch.stop();
      
      // Log API error
      _logger.logApiError(
        method: 'POST',
        endpoint: '/api/send-email-verification',
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );
      
      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // Verify email code method
  Future<Map<String, dynamic>> verifyEmailCode(String email, String code) async {
    final Stopwatch stopwatch = Stopwatch()..start();

    try {
      final body = {
        'email': email,
        'code': code,
      };

      // Log API request
      _logger.logApiRequest(
        method: 'POST',
        endpoint: 'https://hudapi.mbitrix.com/api/verify-email',
        headers: await _getHeaders(),
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.verifyEmailUrl),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      stopwatch.stop();

      // Parse response
      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (e) {
        responseData = <String, dynamic>{};
      }

      // Log API response
      _logger.logApiResponse(
        method: 'POST',
        endpoint: '/api/verify-email',
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200) {
        return {
          'success': true,
          'data': responseData,
          'message': responseData['message'] ?? 'Email verified successfully',
        };
      } else {
        return {
          'success': false,
          'data': responseData,
          'message': responseData['message'] ?? 'Email verification failed',
        };
      }
    } catch (e, stackTrace) {
      stopwatch.stop();
      
      // Log API error
      _logger.logApiError(
        method: 'POST',
        endpoint: '/api/verify-email',
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );
      
      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // Send phone verification code method
  Future<Map<String, dynamic>> sendPhoneVerificationCode(String phone) async {
    final stopwatch = Stopwatch()..start();

    try {
      final body = {
        'phone': _phoneForVerificationApi(phone),
      };

      _logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.sendPhoneVerificationUrl,
        headers: await _getHeaders(),
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.sendPhoneVerificationUrl),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      stopwatch.stop();

      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (e) {
        responseData = <String, dynamic>{};
      }

      _logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.sendPhoneVerificationEndpoint,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      final result = await _handleVerificationHttpResponse(
        response,
        responseData,
      );
      if (result['success'] == true) {
        result['message'] = responseData is Map
            ? (responseData['message'] ??
                'Verification code sent successfully')
            : 'Verification code sent successfully';
      }
      return result;
    } catch (e, stackTrace) {
      stopwatch.stop();

      _logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.sendPhoneVerificationEndpoint,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );

      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // Verify phone code method
  Future<Map<String, dynamic>> verifyPhoneCode(String phone, String code) async {
    final stopwatch = Stopwatch()..start();
    final trimmedCode = code.trim();

    try {
      final body = {
        'phone': _phoneForVerificationApi(phone),
        'code': trimmedCode,
      };

      _logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.verifyPhoneUrl,
        headers: await _getHeaders(),
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.verifyPhoneUrl),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      stopwatch.stop();

      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (e) {
        responseData = <String, dynamic>{};
      }

      _logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.verifyPhoneEndpoint,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      final result = await _handleVerificationHttpResponse(
        response,
        responseData,
      );
      if (result['success'] != true) return result;

      final refresh = await refreshVerificationStatus();
      if (refresh['phoneVerified'] != true) {
        return {
          'success': false,
          'data': responseData,
          'message':
              'Verification could not be confirmed. Please try again.',
        };
      }

      return {
        'success': true,
        'data': responseData,
        'message': responseData is Map
            ? (responseData['message'] ?? 'Phone verified successfully')
            : 'Phone verified successfully',
        'phoneVerified': true,
      };
    } catch (e, stackTrace) {
      stopwatch.stop();

      _logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.verifyPhoneEndpoint,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );

      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  // Email verification method
  static Future<Map<String, dynamic>> verifyEmail({
    required String email,
    required String code,
  }) async {
    final Stopwatch stopwatch = Stopwatch()..start();
    final AppLogger logger = AppLogger();

    try {
      final body = {
        'email': email,
        'code': code,
      };

      // Log API request
      logger.logApiRequest(
        method: 'POST',
        endpoint: ApiConfig.verifyEmailUrl,
        headers: ApiConfig.defaultHeaders,
        body: body,
      );

      final response = await http.post(
        Uri.parse(ApiConfig.verifyEmailUrl),
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode(body),
      );

      stopwatch.stop();

      // Parse response
      dynamic responseData;
      try {
        responseData = jsonDecode(response.body);
      } catch (e) {
        responseData = <String, dynamic>{};
      }

      // Log API response
      logger.logApiResponse(
        method: 'POST',
        endpoint: ApiConfig.verifyEmailUrl,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      if (response.statusCode == 200) {
        return {
          'success': true,
          'data': responseData,
          'message': 'Email verification successful',
        };
      } else {
        return {
          'success': false,
          'data': responseData,
          'message': responseData['message'] ?? 'Email verification failed',
        };
      }
    } catch (e, stackTrace) {
      stopwatch.stop();
      
      // Log API error
      logger.logApiError(
        method: 'POST',
        endpoint: ApiConfig.verifyEmailUrl,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );
      
      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  /// Register or refresh the FCM device token for the authenticated user.
  Future<void> updateDeviceToken(String deviceToken) async {
    await post(
      ApiConfig.deviceTokenEndpoint,
      body: await _fcmTokenBody(deviceToken),
    );
  }

  /// Remove an FCM device token on logout.
  Future<void> removeDeviceToken(String deviceToken) async {
    await delete(
      ApiConfig.deviceTokenEndpoint,
      body: await _fcmTokenBody(deviceToken),
    );
  }

  Future<Map<String, dynamic>> _fcmTokenBody(String fcmToken) async {
    final meta = await DeviceUtils.loginDeviceMetadata();
    final userIdRaw = await _secureStorage.getUserId();
    final userId = int.tryParse(userIdRaw ?? '');
    return {
      'token': fcmToken,
      'device_type': meta['device_type'] ?? 'android',
      if (userId != null) 'user_id': userId,
      if ((meta['device_id'] ?? '').isNotEmpty) 'device_id': meta['device_id'],
    };
  }

  Map<String, dynamic> _mapResponse(dynamic res) {
    if (res == null) return <String, dynamic>{};
    if (res is Map) return Map<String, dynamic>.from(res);
    return <String, dynamic>{'data': res};
  }

  List<Map<String, dynamic>> _listFromResponse(dynamic res, {List<String> keys = const []}) {
    if (res == null) return [];
    if (res is List) {
      return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    if (res is Map) {
      for (final key in ['data', 'conversations', ...keys]) {
        final value = res[key];
        if (value is List) {
          return value.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      }
    }
    return [];
  }

  /// GET /api/chat/package-delivery/conversations
  Future<List<Map<String, dynamic>>> getDeliveryConversations() async {
    try {
      final res = await get(ApiConfig.chatPackageDeliveryConversations);
      return _listFromResponse(res);
    } catch (_) {
      return [];
    }
  }

  /// GET /api/chat/package-delivery/unread-count
  Future<int> getDeliveryUnreadCount() async {
    try {
      final res = await get(ApiConfig.chatPackageDeliveryUnreadCount);
      final map = _mapResponse(res);
      final count = map['unread_count'] ?? map['count'] ?? map['data'];
      if (count is int) return count;
      if (count is Map) {
        final nested = count['unread_count'] ?? count['count'];
        if (nested is int) return nested;
      }
      if (count != null) return int.tryParse(count.toString()) ?? 0;
      return int.tryParse(map['unread_count']?.toString() ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// GET /api/chat/package-delivery/{id}/conversation
  Future<Map<String, dynamic>> getDeliveryConversation(int deliveryId) async {
    final res = await get(ApiConfig.chatPackageDeliveryConversation(deliveryId));
    return _mapResponse(res);
  }

  /// GET /api/chat/package-delivery/{id}/conversation
  /// Creates the conversation only when it does not exist (404), not on server errors.
  Future<Map<String, dynamic>> getOrCreateDeliveryConversation(int deliveryId) async {
    try {
      return await getDeliveryConversation(deliveryId);
    } on NotFoundException {
      return createDeliveryConversation(deliveryId);
    }
  }

  /// POST /api/chat/package-delivery/{id}/conversation
  Future<Map<String, dynamic>> createDeliveryConversation(int deliveryId) async {
    final res = await post(
      ApiConfig.chatPackageDeliveryConversation(deliveryId),
      body: <String, dynamic>{},
    );
    return _mapResponse(res);
  }

  /// POST /api/chat/package-delivery/{id}/messages
  ///
  /// With [attachments] this goes multipart. The API has accepted files on
  /// this route all along - the customer app has been sending photos to
  /// couriers who could not see them - and it validates `message` as
  /// `required_without:attachments`, so a photo with no caption is a
  /// complete message and must not be padded with placeholder text.
  Future<Map<String, dynamic>> sendDeliveryMessage(
    int deliveryId,
    String message, {
    List<File> attachments = const [],
  }) async {
    if (attachments.isEmpty) {
      final res = await post(
        ApiConfig.chatPackageDeliveryMessages(deliveryId),
        body: {'message': message, 'type': 'text'},
      );
      return _mapResponse(res);
    }

    final token = await _secureStorage.getToken();
    final request = http.MultipartRequest(
      'POST',
      Uri.parse(
        '${AppConfig.baseUrl}${ApiConfig.chatPackageDeliveryMessages(deliveryId)}',
      ),
    );
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (message.trim().isNotEmpty) {
      request.fields['message'] = message.trim();
    }
    request.fields['type'] = 'image';
    for (final file in attachments) {
      request.files
          .add(await http.MultipartFile.fromPath('attachments[]', file.path));
    }

    final res = await _sendMultipart(request);
    return _mapResponse(res);
  }

  /// POST /api/chat/package-delivery/{id}/mark-read
  Future<void> markDeliveryConversationRead(int deliveryId) async {
    await post(
      ApiConfig.chatPackageDeliveryMarkRead(deliveryId),
      body: <String, dynamic>{},
    );
  }

  /// POST /api/chat/support
  /// `subject` is `required|string|max:255` and this sent an empty body, so
  /// every attempt 422'd: a courier could not open a support conversation at
  /// all, from the profile page or from the chat screen. The subject is what
  /// support sees as the conversation title, so it is worth saying who is
  /// asking rather than sending a placeholder to satisfy the validator.
  ///
  /// The customer app asks the person what they need help with and sends that.
  /// This app has no such screen, so it sends a sensible default and lets a
  /// caller be specific.
  Future<Map<String, dynamic>> openSupportConversation({
    String subject = 'Courier support request',
  }) async {
    final trimmed = subject.trim();
    final res = await post(
      ApiConfig.chatSupport,
      body: <String, dynamic>{
        'subject': trimmed.isEmpty
            ? 'Courier support request'
            : (trimmed.length > 255 ? trimmed.substring(0, 255) : trimmed),
      },
    );
    return _mapResponse(res);
  }

  /// GET /api/chat/conversations/{id}
  Future<Map<String, dynamic>> getConversation(int conversationId) async {
    final res = await get(ApiConfig.chatConversation(conversationId));
    return _mapResponse(res);
  }

  /// POST /api/chat/conversations/{id}/messages
  Future<Map<String, dynamic>> sendConversationMessage(
    int conversationId,
    String message,
  ) async {
    final res = await post(
      ApiConfig.chatConversationMessages(conversationId),
      body: {'message': message, 'type': 'text'},
    );
    return _mapResponse(res);
  }

  /// POST /api/chat/conversations/{id}/read
  Future<void> markConversationRead(int conversationId) async {
    await post(
      ApiConfig.chatConversationRead(conversationId),
      body: <String, dynamic>{},
    );
  }

  static int _clampNotificationPageSize(int? perPage) {
    final size = perPage ?? 20;
    if (size < 1) return 1;
    if (size > 100) return 100;
    return size;
  }

  /// GET /api/notifications
  Future<NotificationsPage> getNotifications({
    int page = 1,
    int perPage = 20,
    bool unreadOnly = false,
    String? type,
  }) async {
    final query = <String, dynamic>{
      'page': '$page',
      'per_page': '${_clampNotificationPageSize(perPage)}',
    };
    if (unreadOnly) query['unread_only'] = 'true';
    if (type != null && type.isNotEmpty) query['type'] = type;

    final res = await get(
      ApiConfig.notificationsEndpoint,
      queryParams: query,
    );
    return NotificationsPage.fromResponse(_mapResponse(res));
  }

  /// GET /api/notifications/{id}
  Future<AppNotification?> getNotification(String id) async {
    final res = await get(ApiConfig.notificationByIdEndpoint(id));
    final map = _mapResponse(res);
    final data = map['data'];
    if (data is Map) {
      return AppNotification.fromJson(Map<String, dynamic>.from(data));
    }
    if (map.containsKey('id')) {
      return AppNotification.fromJson(map);
    }
    return null;
  }

  /// POST /api/notifications/mark-read
  Future<void> markNotificationRead(String notificationId) async {
    await post(
      ApiConfig.notificationsReadEndpoint,
      body: {'notification_id': notificationId},
    );
  }

  /// POST /api/notifications/mark-all-read
  Future<void> markAllNotificationsRead() async {
    await post(
      ApiConfig.notificationsReadAllEndpoint,
      body: <String, dynamic>{},
    );
  }

  /// POST /api/password/reset-otp — unauthenticated.
  static Future<Map<String, dynamic>> requestPasswordResetOtp({
    required String identifier,
    required String method,
  }) {
    return _passwordResetPost(
      url: ApiConfig.passwordResetOtpUrl,
      body: {'identifier': identifier, 'method': method},
      requiredField: 'reset_id',
    );
  }

  /// POST /api/password/verify-otp — unauthenticated.
  static Future<Map<String, dynamic>> verifyPasswordResetOtp({
    required String resetId,
    required String otp,
  }) {
    return _passwordResetPost(
      url: ApiConfig.passwordVerifyOtpUrl,
      body: {'reset_id': resetId, 'otp': otp},
      requiredField: 'reset_token',
    );
  }

  /// POST /api/password/resend-otp — unauthenticated.
  static Future<Map<String, dynamic>> resendPasswordResetOtp({
    required String resetId,
  }) {
    return _passwordResetPost(
      url: ApiConfig.passwordResendOtpUrl,
      body: {'reset_id': resetId},
    );
  }

  /// POST /api/password/reset-with-token — unauthenticated.
  static Future<Map<String, dynamic>> resetPasswordWithToken({
    required String resetToken,
    required String password,
    required String passwordConfirmation,
  }) {
    return _passwordResetPost(
      url: ApiConfig.passwordResetWithTokenUrl,
      body: {
        'reset_token': resetToken,
        'password': password,
        'password_confirmation': passwordConfirmation,
      },
      successFallback: ForgotPassword.successFallback,
    );
  }

  static Future<Map<String, dynamic>> _passwordResetPost({
    required String url,
    required Map<String, dynamic> body,
    String? requiredField,
    String? successFallback,
  }) async {
    final logger = AppLogger();
    final stopwatch = Stopwatch()..start();
    try {
      logger.logApiRequest(
        method: 'POST',
        endpoint: url,
        headers: ApiConfig.defaultHeaders,
        body: body,
      );

      final response = await http.post(
        Uri.parse(url),
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode(body),
      );
      stopwatch.stop();

      dynamic responseData;
      try {
        responseData =
            response.body.isEmpty ? null : jsonDecode(response.body);
      } catch (_) {
        responseData = response.body;
      }

      logger.logApiResponse(
        method: 'POST',
        endpoint: url,
        statusCode: response.statusCode,
        headers: response.headers,
        responseBody: responseData,
        duration: stopwatch.elapsed,
      );

      // Surface the error code from the body so callers can branch on it.
      final bodyCode = responseData is Map
          ? responseData['code']?.toString()
          : null;

      final ok = response.statusCode >= 200 && response.statusCode < 300;
      if (!ok) {
        return {
          'success': false,
          'code': bodyCode,
          'data': responseData,
          'message': ForgotPassword.errorMessage(
            response.statusCode,
            responseData,
          ),
        };
      }

      // Support both flat { reset_id, ... } and wrapped { data: { reset_id } }.
      dynamic dataPayload = responseData;
      if (responseData is Map &&
          responseData['data'] is Map &&
          requiredField != null &&
          ForgotPassword.requiredString(responseData, requiredField) == null) {
        dataPayload = responseData['data'];
      }

      if (requiredField != null &&
          ForgotPassword.requiredString(dataPayload, requiredField) == null) {
        return {
          'success': false,
          'data': dataPayload,
          'message': ForgotPassword.invalidServerResponse,
        };
      }

      var message = successFallback ?? '';
      if (responseData is Map &&
          responseData['message'] != null &&
          responseData['message'].toString().trim().isNotEmpty) {
        message = responseData['message'].toString();
      } else if (successFallback != null) {
        message = successFallback;
      }

      return {
        'success': true,
        'code': bodyCode,
        'data': dataPayload,
        'message': message,
      };
    } catch (e, stackTrace) {
      stopwatch.stop();
      logger.logApiError(
        method: 'POST',
        endpoint: url,
        error: e,
        stackTrace: stackTrace,
        duration: stopwatch.elapsed,
      );
      return {
        'success': false,
        'data': null,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }
}