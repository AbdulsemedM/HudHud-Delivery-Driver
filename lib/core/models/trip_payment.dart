import 'package:hudhud_delivery_driver/core/models/parcel_extras.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';

/// What the rider has to do about the money on the trip they accepted.
enum TripPaymentKind {
  /// Collect cash from the customer at drop-off.
  collectAtDropoff,

  /// Collect cash from the sender at pickup (sender-pays-at-pickup parcel).
  collectAtPickup,

  /// Nothing to collect: paid online, or the cash was already taken.
  nothingToCollect,

  /// The payload does not say. Show nothing rather than guess.
  unknown,
}

/// The cash-or-paid reminder on the active trip card.
///
/// Riders were asking customers "is this COD?" at the door. The offer screen
/// said so, but once accepted the trip card did not, so this keeps it in front
/// of them for the whole trip.
///
/// [amount] is only set when it is the figure the rider actually collects. A
/// wrong number is worse than none, so it is left null rather than guessed.
class TripPayment {
  const TripPayment(this.kind, {this.amount, this.currency});

  static const unknown = TripPayment(TripPaymentKind.unknown);
  static const nothingToCollect = TripPayment(TripPaymentKind.nothingToCollect);

  final TripPaymentKind kind;
  final double? amount;
  final String? currency;

  bool get isCash =>
      kind == TripPaymentKind.collectAtDropoff ||
      kind == TripPaymentKind.collectAtPickup;

  /// The methods the API collects at the handover
  /// (`PackageDelivery::PAY_ON_DELIVERY_METHODS`, `Order` cash_on_delivery).
  static const cashMethods = {
    'cash',
    'cash_on_delivery',
    'cod',
    'wallet_plus_cash',
  };

  static const _paidStatuses = {'completed', 'paid', 'settled'};

  static bool isCashMethod(String? method) =>
      cashMethods.contains((method ?? '').trim().toLowerCase());

  /// A food order: `cash_on_delivery` means the rider collects the full
  /// `total_amount` (the API settles exactly that). Every other method is
  /// paid before dispatch.
  static TripPayment forFood({
    String? paymentMethod,
    double? totalAmount,
    String? currency,
  }) {
    final method = (paymentMethod ?? '').trim();
    if (method.isEmpty) return unknown;
    if (!isCashMethod(method)) return nothingToCollect;
    return TripPayment(
      TripPaymentKind.collectAtDropoff,
      amount: totalAmount != null && totalAmount > 0 ? totalAmount : null,
      currency: currency,
    );
  }

  /// A parcel, from the driver delivery detail payload.
  ///
  /// Prefers the API's `collection` block, which carries the real amount
  /// (goods + fee on a merchant-COD parcel). Without it (an API that predates
  /// it) the cash/paid answer comes from `payment`, and the amount is only
  /// trusted on a street pickup, where `payment.amount` IS what is collected;
  /// on other parcels it is the fee alone, short by any goods value.
  ///
  /// [extras] (`/driver/parcels/{id}`) names a sender-pays-at-pickup parcel,
  /// which is also stored as plain `cash`, so `payment` alone would tell the
  /// rider to collect again at the door after the sender already paid.
  static TripPayment forParcel(
    Map<String, dynamic> delivery, {
    bool isStreetPickup = false,
    ParcelExtras? extras,
  }) {
    final collection = JsonParse.toMap(delivery['collection']);
    if (collection != null) {
      if (!JsonParse.toBool(collection['cash'])) return nothingToCollect;
      final atPickup = collection['timing']?.toString() == 'pickup';
      if (!JsonParse.toBool(collection['required'], defaultValue: true)) {
        return nothingToCollect;
      }
      return TripPayment(
        atPickup
            ? TripPaymentKind.collectAtPickup
            : TripPaymentKind.collectAtDropoff,
        amount: _positive(collection['amount']),
        currency: collection['currency']?.toString(),
      );
    }

    final payment = JsonParse.toMap(delivery['payment']);
    final method = (payment?['method'] ?? delivery['payment_method'])
        ?.toString();
    final cash = isCashMethod(method) || delivery['cash_on_delivery'] == true;
    if (!cash) {
      return (method ?? '').trim().isEmpty ? unknown : nothingToCollect;
    }
    final status =
        payment?['status']?.toString().toLowerCase().trim() ??
        delivery['payment_status']?.toString().toLowerCase().trim() ??
        '';
    if (_paidStatuses.contains(status)) return nothingToCollect;

    final currency = (payment?['currency'] ?? delivery['currency'])?.toString();
    if (extras?.paymentTiming == 'pickup') {
      final pickupCash = extras!.collectAtPickup;
      if (pickupCash?.collected == true) return nothingToCollect;
      return TripPayment(
        TripPaymentKind.collectAtPickup,
        amount: pickupCash == null ? null : _positive(pickupCash.amount),
        currency: pickupCash?.currency ?? currency,
      );
    }

    return TripPayment(
      TripPaymentKind.collectAtDropoff,
      amount: isStreetPickup
          ? _positive(payment?['amount'] ?? delivery['total_amount'])
          : null,
      currency: currency,
    );
  }

  static double? _positive(Object? raw) {
    final value = JsonParse.toDouble(raw);
    return value != null && value > 0 ? value : null;
  }
}
