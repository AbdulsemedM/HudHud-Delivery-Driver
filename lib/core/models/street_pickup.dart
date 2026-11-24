import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';

/// One address from GET /driver/places/search (always has coordinates).
class PlaceResult {
  const PlaceResult({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
  });

  final String name;
  final String address;
  final double latitude;
  final double longitude;

  /// What goes in the address field and on the order.
  String get label {
    if (address.isEmpty) return name;
    if (name.isEmpty || address.startsWith(name)) return address;
    return '$name, $address';
  }

  static PlaceResult? fromJson(dynamic raw) {
    final map = JsonParse.toMap(raw);
    if (map == null) return null;
    final lat = JsonParse.toDouble(map['lat'] ?? map['latitude']);
    final lng = JsonParse.toDouble(map['lng'] ?? map['longitude']);
    if (lat == null || lng == null) return null;
    final name = map['name']?.toString().trim() ?? '';
    final address = map['address']?.toString().trim() ?? '';
    if (name.isEmpty && address.isEmpty) return null;
    return PlaceResult(
      name: name,
      address: address,
      latitude: lat,
      longitude: lng,
    );
  }

  static List<PlaceResult> listFrom(dynamic res) {
    final map = JsonParse.toMap(res);
    final raw = map != null ? map['data'] : res;
    if (raw is! List) return const [];
    return raw.map(fromJson).whereType<PlaceResult>().toList();
  }
}

/// Wallet check returned with a quote: can this rider take a cash order?
class StreetPickupWallet {
  const StreetPickupWallet({
    required this.canCreate,
    required this.requiredAmount,
    required this.currentBalance,
    required this.deficit,
  });

  final bool canCreate;
  final double requiredAmount;
  final double currentBalance;
  final double deficit;

  static StreetPickupWallet? fromJson(dynamic raw) {
    final map = JsonParse.toMap(raw);
    if (map == null) return null;
    return StreetPickupWallet(
      canCreate: JsonParse.toBool(map['can_create'], defaultValue: true),
      requiredAmount: JsonParse.toDouble(map['required_amount']) ?? 0,
      currentBalance: JsonParse.toDouble(map['current_balance']) ?? 0,
      deficit: JsonParse.toDouble(map['deficit']) ?? 0,
    );
  }
}

/// POST /driver/orders/street-pickup/quote: the price the order will have.
class StreetPickupQuote {
  const StreetPickupQuote({
    required this.price,
    required this.currency,
    required this.distanceKm,
    required this.durationMinutes,
    required this.routeSource,
    this.wallet,
  });

  final double price;
  final String currency;
  final double distanceKm;
  final int durationMinutes;

  /// `straight_line` when no router answered: the distance is an estimate.
  final String routeSource;
  final StreetPickupWallet? wallet;

  bool get isApproximateRoute => routeSource == 'straight_line';

  static StreetPickupQuote? fromJson(dynamic res) {
    final root = JsonParse.toMap(res);
    if (root == null) return null;
    final map = JsonParse.toMap(root['data']) ?? root;
    final price = JsonParse.toDouble(map['price']);
    if (price == null) return null;
    final route = JsonParse.toMap(map['route']);
    return StreetPickupQuote(
      price: price,
      currency: map['currency']?.toString() ?? 'ETB',
      distanceKm: JsonParse.toDouble(map['distance_km']) ?? 0,
      durationMinutes: JsonParse.toInt(map['duration_minutes']) ?? 0,
      routeSource: route?['source']?.toString() ?? '',
      wallet: StreetPickupWallet.fromJson(map['wallet']),
    );
  }
}

/// Reasons accepted by POST /driver/orders/{id}/cancel for a street pickup.
enum StreetPickupCancelReason {
  customerUnavailable('customer_unavailable', 'Customer not available'),
  customerCancelled('customer_cancelled', 'Customer cancelled'),
  wrongAddress('wrong_address', 'Wrong or unreachable address'),
  itemProblem('item_problem', 'Problem with the item'),
  other('other', 'Other');

  const StreetPickupCancelReason(this.code, this.label);

  final String code;
  final String label;
}
