/// The calling endpoints, which until now nothing in this app called.
///
/// Every route below has existed and been tested on the server since before
/// this file did. Grepping this app for `/calls/` returned nothing.
///
/// Shaped for this app's ApiService, which takes a PATH (not a full URL),
/// returns the decoded body as `dynamic`, and attaches the Bearer itself.
library;

import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';

import 'call_transport.dart';

/// An ICE server list, with the one fact that decides whether a call works
/// in the field.
class IceConfig {
  const IceConfig({required this.servers, required this.turnAvailable});

  final List<Map<String, dynamic>> servers;

  /// False means STUN only. A direct path between two phones works on wifi
  /// and fails between two phones on Ethiopian mobile data, where both sit
  /// behind carrier NAT — so this is the difference between "calling works"
  /// and "calling works in the office".
  final bool turnAvailable;

  static const unavailable = IceConfig(servers: [], turnAvailable: false);
}

class CallApi implements CallSignalSource {
  // getIt, like every other caller in this app. A fresh ApiService would
  // have no auth interceptor and every call would come back 401.
  CallApi({ApiService? api}) : _api = api ?? getIt<ApiService>();

  final ApiService _api;

  static Map<String, dynamic>? _asMap(dynamic raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : null;

  /// Start a call. The server decides whether it is allowed — the two must
  /// share a job that is still running — so a refusal is expected.
  Future<String?> initiate(int calleeId) async {
    final body = _asMap(await _api.post(
      '/calls/initiate',
      body: {'callee_id': calleeId},
    ));
    final uid = _asMap(body?['data'])?['call_uid'];
    return uid is String ? uid : null;
  }

  Future<void> accept(String uid) async => _api.post('/calls/$uid/accept');

  Future<void> reject(String uid, {String reason = 'declined'}) async =>
      _api.post('/calls/$uid/reject', body: {'reason': reason});

  Future<void> end(String uid, {String reason = 'hangup'}) async =>
      _api.post('/calls/$uid/end', body: {'reason': reason});

  /// type is offer | answer | ice. The server never parses the payload.
  Future<void> signal(String uid, String type, Object data) async =>
      _api.post('/calls/$uid/signal', body: {'type': type, 'data': data});

  @override
  Future<DrainResult> drain(String callUid, int after) async {
    final body = _asMap(await _api.get(
      '/calls/$callUid/signals',
      queryParams: {'after': after},
      // A drain runs once a second during a negotiation. Logging every one
      // would bury whatever else is in the log that day.
      logTraffic: false,
    ));
    final data = _asMap(body?['data']);
    if (data == null) return DrainResult(signals: const [], cursor: after);

    final raw = data['signals'];
    final signals = <CallSignalMessage>[];
    if (raw is List) {
      for (final item in raw) {
        final parsed = CallSignalMessage.fromJson(item);
        if (parsed != null) signals.add(parsed);
      }
    }

    final cursor = data['cursor'];
    final status = data['status'];

    return DrainResult(
      signals: signals,
      // Never fall back to 0: a cursor that resets redelivers the whole
      // call, `ended` included.
      cursor: cursor is int ? cursor : after,
      status: status is String ? status : null,
    );
  }

  Future<IceConfig> iceServers() async {
    try {
      final body = _asMap(await _api.get('/calls/ice-servers'));
      final list = body?['data'];
      if (list is! List) return IceConfig.unavailable;

      return IceConfig(
        servers: list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(growable: false),
        turnAvailable: body?['turn_available'] == true,
      );
    } catch (_) {
      // Without a server list a peer connection cannot be built at all, so
      // this is "calling unavailable" rather than trying and failing
      // silently.
      return IceConfig.unavailable;
    }
  }
}
