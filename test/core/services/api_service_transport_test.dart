import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hudhud_delivery_driver/core/config/api_config.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/secure_storage_service.dart';
import 'package:hudhud_delivery_driver/core/utils/driver_error_messages.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/logger.dart';

/// No platform channel: the tests never sign in.
class _NoTokenStorage extends SecureStorageService {
  _NoTokenStorage() : super(secureStorage: const FlutterSecureStorage());

  @override
  Future<String?> getToken() async => null;
}

ApiService _api(MockClient client) => ApiService(
      client: client,
      secureStorage: _NoTokenStorage(),
      logger: AppLogger(),
    );

http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

void main() {
  test('403 DRIVER_CITY_MISMATCH keeps its code', () async {
    final api = _api(MockClient((_) async => _json(403, {
          'success': false,
          'code': 'DRIVER_CITY_MISMATCH',
          'message': 'This request is in Hargeisa. You can only take requests in Addis Ababa.',
        })));
    await expectLater(
      api.acceptFoodOrder(41),
      throwsA(isA<ForbiddenException>()
          .having((e) => e.code, 'code', 'DRIVER_CITY_MISMATCH')),
    );
  });

  test('409 DISPATCH_OFFER_REQUIRED on the legacy accept', () async {
    late http.Request sent;
    final api = _api(MockClient((request) async {
      sent = request;
      return _json(409, {
        'success': false,
        'code': 'DISPATCH_OFFER_REQUIRED',
        'message': 'HudHud assigns this order. Wait for an order offer on your screen.',
      });
    }));
    Object? error;
    try {
      await api.acceptFoodOrder(41, pickupOtp: '1234');
    } catch (e) {
      error = e;
    }
    expect(sent.url.path, endsWith(ApiConfig.driverOrderAcceptEndpoint(41)));
    expect(jsonDecode(sent.body), {'pickup_otp': '1234'});
    expect(DriverErrorMessages.codeOf(error!), 'DISPATCH_OFFER_REQUIRED');
  });

  test('503 EXCHANGE_RATE_MISSING is a retryable ServerException', () async {
    final api = _api(MockClient((_) async => _json(503, {
          'success': false,
          'code': 'EXCHANGE_RATE_MISSING',
          'message': 'This order cannot be settled right now.',
          'retryable': true,
        })));
    Object? error;
    try {
      await api.completeFoodOrder(41);
    } catch (e) {
      error = e;
    }
    expect(error, isA<ServerException>());
    expect(DriverErrorMessages.isRetryable(error!), isTrue);
    expect(DriverErrorMessages.keyFor(error), 'errors.exchange_rate_missing');
  });

  test('a dropped connection becomes a retryable NetworkException', () async {
    final api = _api(MockClient((_) async {
      throw http.ClientException('Connection closed before full header');
    }));
    Object? error;
    try {
      await api.completeFoodOrder(41);
    } catch (e) {
      error = e;
    }
    expect(error, isA<NetworkException>());
    expect(DriverErrorMessages.isRetryable(error!), isTrue);
  });

  test('cancel uses the real route with a reason', () async {
    late http.Request sent;
    final api = _api(MockClient((request) async {
      sent = request;
      return _json(200, {'success': true});
    }));
    await api.cancelDeliveryRequest(77);
    expect(sent.url.path, endsWith('/driver/services/delivery/cancel'));
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body['delivery_id'], 77);
    expect(body['cancellation_reason'], isNotEmpty);
    expect(body['cancelled_by'], 'driver');
  });

  test('requests have an upper time bound', () {
    expect(ApiService.defaultRequestTimeout, const Duration(seconds: 30));
    expect(DriverErrorMessages.isRetryable(TimeoutException('x')), isTrue);
  });

  test('handyman request actions use /handyman/requests/{id}/...', () async {
    final paths = <String>[];
    final api = _api(MockClient((request) async {
      paths.add('${request.method} ${request.url.path}');
      return _json(200, {'success': true});
    }));
    await api.acceptHandymanServiceRequest(5);
    await api.cancelHandymanServiceRequest(5);
    await api.getHandymanProfileByUserId(9);
    await api.updateOwnHandymanProfile({'bio': 'x'});
    expect(paths, [
      'POST /api/handyman/requests/5/accept',
      'POST /api/handyman/requests/5/cancel',
      'GET /api/admin/handyman/9',
      'POST /api/handyman/profile',
    ]);
    expect(ApiConfig.handymanServiceRequestsEndpoint,
        '/handyman/requests/available');
  });

  test('legacy accept returns the order for the start screen', () async {
    final api = _api(MockClient((_) async => _json(200, {
          'success': true,
          'order': {'id': 41, 'status': 'accepted', 'pickup_otp_required': true},
        })));
    final res = await api.acceptFoodOrder(41);
    expect((res['order'] as Map)['id'], 41);
  });

  /// `subject` is required|string|max:255 on POST /api/chat/support, and this
  /// sent an empty body - so a courier could not open a support conversation
  /// at all, from the profile page or from the chat screen. 422, every time.
  test('opening support sends a subject, because the route requires one',
      () async {
    late http.Request sent;
    final api = _api(MockClient((req) async {
      sent = req;
      return _json(201, {
        'success': true,
        'data': {'conversation_id': 7},
      });
    }));

    await api.openSupportConversation();

    expect(sent.url.path, endsWith('/chat/support'));
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body['subject'], isA<String>());
    expect((body['subject'] as String).trim(), isNotEmpty);
  });

  test('a caller can say what the support conversation is about', () async {
    late http.Request sent;
    final api = _api(MockClient((req) async {
      sent = req;
      return _json(201, {
        'success': true,
        'data': {'conversation_id': 8},
      });
    }));

    await api.openSupportConversation(subject: 'Cannot complete delivery 41');

    expect(jsonDecode(sent.body)['subject'], 'Cannot complete delivery 41');
  });

  /// max:255 - a long subject must not become a 422 of its own.
  test('an over-long subject is trimmed to what the route accepts', () async {
    late http.Request sent;
    final api = _api(MockClient((req) async {
      sent = req;
      return _json(201, {
        'success': true,
        'data': {'conversation_id': 9},
      });
    }));

    await api.openSupportConversation(subject: 'x' * 400);

    expect((jsonDecode(sent.body)['subject'] as String).length, 255);
  });

  // Address search passed lat/lng as doubles; Uri.replace threw before the
  // request left the phone, so riders always saw "Search is unavailable".
  test('place search and reverse send numeric coordinates', () async {
    final sent = <Uri>[];
    final api = _api(MockClient((request) async {
      sent.add(request.url);
      if (request.url.path.endsWith('/reverse')) {
        return _json(200, {
          'success': true,
          'data': {'name': 'Meskel Square', 'address': 'Meskel Square, Addis Ababa'},
        });
      }
      return _json(200, {
        'success': true,
        'source': 'photon',
        'data': [
          {'name': 'Bole', 'address': 'Bole, Addis Ababa', 'lat': 8.98, 'lng': 38.83},
        ],
      });
    }));

    final results = await api.searchPlaces('bole', biasLatitude: 8.9975, biasLongitude: 38.82712);
    expect(results.single.name, 'Bole');
    expect(sent.last.queryParameters, {'q': 'bole', 'lat': '8.9975', 'lng': '38.82712'});

    expect(await api.reversePlace(9.0105, 38.7613), 'Meskel Square, Addis Ababa');
    expect(sent.last.queryParameters['lat'], '9.0105');
  });

  test('queryStrings stringifies values and drops nulls', () {
    expect(ApiService.queryStrings(null), isNull);
    expect(
      ApiService.queryStrings({'a': 1, 'b': 2.5, 'c': true, 'd': null, 'e': [1, 2]}),
      {'a': '1', 'b': '2.5', 'c': 'true', 'e': ['1', '2']},
    );
  });
}
