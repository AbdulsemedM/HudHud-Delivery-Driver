import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';
import 'package:hudhud_delivery_driver/core/utils/request_time.dart';

/// A food / gift order assigned to the driver, from
/// `GET /api/driver/orders/active` (`DriverController::activeOrders`).
///
/// For a Phase 6 gift order the API runs `GiftOrderService::presentForDriver`:
/// `is_gift: true`, `recipient: {name, phone}`, the recipient replaces the
/// payer in `customer`, the payer's gift message is removed, and
/// `delivery_otp_required` says whether completion needs a 4-digit code. It
/// now covers TWO cases and the app cannot tell them apart from the flag
/// alone, which is deliberate - the rider does the same thing either way:
///
///   a gift      the recipient was SENT the code (gifting.require_delivery_otp)
///   any order   the customer sees the code IN THEIR OWN APP after the rider
///               asks for it (delivery.require_otp). Nothing is sent, so
///               there is no SMS to fail to arrive.
///
/// For the second case the rider taps "ask for code" first, which is why
/// `isGift` decides whether that button appears rather than whether the code
/// entry does.
class DriverFoodOrder {
  const DriverFoodOrder({
    required this.id,
    this.orderNumber,
    this.status,
    this.nextAction,
    this.isGift = false,
    this.contactName,
    this.contactPhone,
    this.customerUserId,
    this.vendorName,
    this.pickupAddress,
    this.deliveryAddress,
    this.deliveryNotes,
    this.deliveryLatitude,
    this.deliveryLongitude,
    this.pickupLatitude,
    this.pickupLongitude,
    this.totalAmount,
    this.currency,
    this.paymentMethod,
    this.deliveryOtpRequired = false,
    this.deliveryPhotoRequired = false,
    this.pickupOtpRequired = false,
    this.pickupPaymentRequired = false,
    this.pickupPaymentPaid = false,
    this.pickupPaymentAmount = 0.0,
    this.pickupPaymentCurrency = '',
    this.waitingForFood = false,
    this.requestedAt,
    this.pickupPhone,
    this.pickupMapUrl,
    this.dropoffMapUrl,
    this.arrivedAtPickup = false,
    this.arrivedAtDropoff = false,
    this.noShowAllowedFrom,
  });

  final int id;
  final String? orderNumber;
  final String? status;

  /// `start` or `complete` (server hint; derived from [status] if absent).
  final String? nextAction;
  final bool isGift;

  /// Who the driver calls / texts: the recipient for a gift, else the
  /// customer.
  final String? contactName;
  final String? contactPhone;

  /// The ACCOUNT HOLDER's user id, which is what `/calls/initiate` wants.
  ///
  /// Deliberately not the gift recipient: CallEligibility pairs the order's
  /// `user_id` with its `driver_id`, and a gift recipient is usually neither.
  /// Calling them in the app is not possible, so a gift keeps the dialler.
  final int? customerUserId;
  final String? vendorName;
  final String? pickupAddress;
  final String? deliveryAddress;
  final String? deliveryNotes;
  final double? deliveryLatitude;
  final double? deliveryLongitude;

  /// The restaurant, from `navigation.pickup` (FoodRiderSteps::present).
  /// Draws the pickup leg on the home map.
  final double? pickupLatitude;
  final double? pickupLongitude;
  final double? totalAmount;

  /// Order currency (`USD` in Hargeisa); null means ETB.
  final String? currency;
  final String? paymentMethod;

  /// True when the API will refuse completion without `delivery_otp`.
  final bool deliveryOtpRequired;

  /// `delivery_photo_required`: the driver must attach a photo at the door
  /// before the API will accept the completion (422 DELIVERY_PROOF_REQUIRED).
  /// Server-side setting `delivery.require_photo_proof`.
  final bool deliveryPhotoRequired;

  /// Phase 10: a system-dispatched order whose restaurant pickup code was
  /// not checked at accept — start (pickup) needs the 4-digit `pickup_otp`.
  final bool pickupOtpRequired;

  /// Does this rider owe the store money before they can collect?
  ///
  /// Decided by the server, not here: whether the pickup model is on at all
  /// is a setting, and the amount is the store's net, which this app is never
  /// otherwise shown.
  final bool pickupPaymentRequired;

  /// Already paid for this order. Swaps the pay button for the return action.
  final bool pickupPaymentPaid;

  final double pickupPaymentAmount;
  final String pickupPaymentCurrency;

  /// Phase 10: assigned while the restaurant is still cooking (`preparing`).
  final bool waitingForFood;

  /// When the customer placed the order (local time); null when not sent.
  final DateTime? requestedAt;

  /// The restaurant / branch phone (`pickup_phone`).
  final String? pickupPhone;

  /// Google Maps directions to the restaurant and to the customer
  /// (`navigation.pickup|dropoff.google_maps_url`).
  final String? pickupMapUrl;
  final String? dropoffMapUrl;

  /// The rider said "I'm here" (`arrived_at_pickup_at` / `..._dropoff_at`).
  final bool arrivedAtPickup;
  final bool arrivedAtDropoff;

  /// When "customer didn't come" unlocks: 10 minutes after arriving at the
  /// door (`no_show_allowed_from`). Null before arriving.
  final DateTime? noShowAllowedFrom;

  /// Assigned before pickup (system dispatch / ops): still with the restaurant.
  static const Set<String> _beforePickupStatuses = {
    'accepted',
    'preparing',
    'ready_for_pickup',
  };

  static const Set<String> _inTransitStatuses = {
    'in_transit',
    'picked_up',
    'on_the_way',
    'in_progress',
  };

  bool get canStart =>
      nextAction == 'start' ||
      (nextAction == null && _beforePickupStatuses.contains(status));

  bool get canComplete =>
      nextAction == 'complete' ||
      (nextAction == null && _inTransitStatuses.contains(status));

  /// Same order after a lifecycle step (e.g. `in_transit` after start).
  /// The same order, now paid for at pickup.
  ///
  /// A copy rather than a mutation because this model is immutable
  /// everywhere else, and a half-mutable model is how a screen ends up
  /// showing one thing while the list behind it shows another.
  DriverFoodOrder markPickupPaid() => DriverFoodOrder(
        id: id,
        orderNumber: orderNumber,
        status: status,
        nextAction: nextAction,
        isGift: isGift,
        contactName: contactName,
        contactPhone: contactPhone,
        customerUserId: customerUserId,
        vendorName: vendorName,
        pickupAddress: pickupAddress,
        deliveryAddress: deliveryAddress,
        deliveryNotes: deliveryNotes,
        deliveryLatitude: deliveryLatitude,
        deliveryLongitude: deliveryLongitude,
        pickupLatitude: pickupLatitude,
        pickupLongitude: pickupLongitude,
        totalAmount: totalAmount,
        currency: currency,
        paymentMethod: paymentMethod,
        deliveryOtpRequired: deliveryOtpRequired,
        deliveryPhotoRequired: deliveryPhotoRequired,
        pickupOtpRequired: pickupOtpRequired,
        pickupPaymentRequired: pickupPaymentRequired,
        pickupPaymentPaid: true,
        pickupPaymentAmount: pickupPaymentAmount,
        pickupPaymentCurrency: pickupPaymentCurrency,
        waitingForFood: waitingForFood,
        requestedAt: requestedAt,
        pickupPhone: pickupPhone,
        pickupMapUrl: pickupMapUrl,
        dropoffMapUrl: dropoffMapUrl,
        arrivedAtPickup: arrivedAtPickup,
        arrivedAtDropoff: arrivedAtDropoff,
        noShowAllowedFrom: noShowAllowedFrom,
      );

  /// The same order after "I'm at the restaurant / customer".
  DriverFoodOrder markArrived(String stop) => DriverFoodOrder(
        id: id,
        orderNumber: orderNumber,
        status: status,
        nextAction: nextAction,
        isGift: isGift,
        contactName: contactName,
        contactPhone: contactPhone,
        customerUserId: customerUserId,
        vendorName: vendorName,
        pickupAddress: pickupAddress,
        deliveryAddress: deliveryAddress,
        deliveryNotes: deliveryNotes,
        deliveryLatitude: deliveryLatitude,
        deliveryLongitude: deliveryLongitude,
        pickupLatitude: pickupLatitude,
        pickupLongitude: pickupLongitude,
        totalAmount: totalAmount,
        currency: currency,
        paymentMethod: paymentMethod,
        deliveryOtpRequired: deliveryOtpRequired,
        deliveryPhotoRequired: deliveryPhotoRequired,
        pickupOtpRequired: pickupOtpRequired,
        pickupPaymentRequired: pickupPaymentRequired,
        pickupPaymentPaid: pickupPaymentPaid,
        pickupPaymentAmount: pickupPaymentAmount,
        pickupPaymentCurrency: pickupPaymentCurrency,
        waitingForFood: waitingForFood,
        requestedAt: requestedAt,
        pickupPhone: pickupPhone,
        pickupMapUrl: pickupMapUrl,
        dropoffMapUrl: dropoffMapUrl,
        arrivedAtPickup: arrivedAtPickup || stop == 'pickup',
        arrivedAtDropoff: arrivedAtDropoff || stop == 'dropoff',
        noShowAllowedFrom: noShowAllowedFrom ??
            (stop == 'dropoff'
                ? DateTime.now().add(const Duration(minutes: 10))
                : null),
      );

  DriverFoodOrder withStatus(String newStatus, {String? newNextAction}) {
    return DriverFoodOrder(
      id: id,
      orderNumber: orderNumber,
      status: newStatus,
      nextAction: newNextAction,
      isGift: isGift,
      contactName: contactName,
      contactPhone: contactPhone,
      customerUserId: customerUserId,
      vendorName: vendorName,
      pickupAddress: pickupAddress,
      deliveryAddress: deliveryAddress,
      deliveryNotes: deliveryNotes,
      deliveryLatitude: deliveryLatitude,
      deliveryLongitude: deliveryLongitude,
      pickupLatitude: pickupLatitude,
      pickupLongitude: pickupLongitude,
      totalAmount: totalAmount,
      currency: currency,
      paymentMethod: paymentMethod,
      deliveryOtpRequired: deliveryOtpRequired,
      deliveryPhotoRequired: deliveryPhotoRequired,
      // The pickup payment and whether it is paid both survive a status
      // change: a rider who has paid still needs the return action after
      // the order moves to in_transit.
      pickupPaymentRequired: pickupPaymentRequired,
      pickupPaymentPaid: pickupPaymentPaid,
      pickupPaymentAmount: pickupPaymentAmount,
      pickupPaymentCurrency: pickupPaymentCurrency,
      // Picked up: the pickup code is behind us.
      pickupOtpRequired:
          _beforePickupStatuses.contains(newStatus) && pickupOtpRequired,
      waitingForFood: newStatus == 'preparing' && waitingForFood,
      requestedAt: requestedAt,
      pickupPhone: pickupPhone,
      pickupMapUrl: pickupMapUrl,
      dropoffMapUrl: dropoffMapUrl,
      arrivedAtPickup: arrivedAtPickup,
      arrivedAtDropoff: arrivedAtDropoff,
      noShowAllowedFrom: noShowAllowedFrom,
    );
  }

  String get displayNumber {
    final number = orderNumber?.trim();
    return number == null || number.isEmpty ? '#$id' : number;
  }

  static DriverFoodOrder? fromJson(dynamic raw) {
    final map = JsonParse.toMap(raw);
    if (map == null) return null;
    final id = JsonParse.toInt(map['id']);
    if (id == null || id <= 0) return null;

    final isGift = JsonParse.toBool(map['is_gift']);
    final recipient = JsonParse.toMap(map['recipient']);
    final customer =
        JsonParse.toMap(map['customer']) ?? JsonParse.toMap(map['user']);
    final contact = isGift && recipient != null ? recipient : customer;
    final vendor = JsonParse.toMap(map['vendor']);
    final navigation = JsonParse.toMap(map['navigation']);
    final pickupNav = JsonParse.toMap(navigation?['pickup']);
    final dropoffNav = JsonParse.toMap(navigation?['dropoff']);

    return DriverFoodOrder(
      id: id,
      orderNumber: _text(map['order_number']),
      status: _text(map['status'])?.toLowerCase(),
      nextAction: _text(map['next_action'])?.toLowerCase(),
      isGift: isGift,
      contactName: _text(contact?['name']),
      contactPhone: _text(contact?['phone']),
      // From `customer`/`user`, never from `contact`: for a gift, `contact`
      // is the recipient, whose id (if any) is not the order's user_id.
      customerUserId: _positiveId(customer?['id'] ?? customer?['user_id']),
      vendorName: _text(vendor?['shop_name']) ??
          _text(vendor?['business_name']) ??
          _text(vendor?['name']),
      pickupAddress: _text(map['pickup_location']),
      deliveryAddress: _text(map['delivery_address']) ??
          _text(map['delivery_location']),
      deliveryNotes: _text(map['delivery_notes']),
      deliveryLatitude: JsonParse.toDouble(map['delivery_latitude']) ??
          JsonParse.toDouble(dropoffNav?['latitude']),
      deliveryLongitude: JsonParse.toDouble(map['delivery_longitude']) ??
          JsonParse.toDouble(dropoffNav?['longitude']),
      pickupLatitude: JsonParse.toDouble(pickupNav?['latitude']),
      pickupLongitude: JsonParse.toDouble(pickupNav?['longitude']),
      totalAmount: JsonParse.toDouble(map['total_amount']),
      currency: _text(map['currency'])?.toUpperCase(),
      paymentMethod: _text(map['payment_method']),
      deliveryOtpRequired: JsonParse.toBool(map['delivery_otp_required']),
      deliveryPhotoRequired: JsonParse.toBool(map['delivery_photo_required']),
      pickupOtpRequired: JsonParse.toBool(map['pickup_otp_required']),
      pickupPaymentRequired:
          JsonParse.toBool((map['pickup_payment'] as Map?)?['required']),
      pickupPaymentPaid:
          JsonParse.toBool((map['pickup_payment'] as Map?)?['paid']),
      pickupPaymentAmount:
          JsonParse.toDouble((map['pickup_payment'] as Map?)?['amount']) ?? 0,
      pickupPaymentCurrency:
          ((map['pickup_payment'] as Map?)?['currency'] ?? '').toString(),
      waitingForFood: JsonParse.toBool(map['waiting_for_food']),
      requestedAt: RequestTime.of(map),
      pickupPhone: _text(map['pickup_phone']),
      pickupMapUrl:
          _text(JsonParse.toMap(navigation?['pickup'])?['google_maps_url']),
      dropoffMapUrl:
          _text(JsonParse.toMap(navigation?['dropoff'])?['google_maps_url']),
      arrivedAtPickup: _text(map['arrived_at_pickup_at']) != null,
      arrivedAtDropoff: _text(map['arrived_at_dropoff_at']) != null,
      noShowAllowedFrom:
          DateTime.tryParse(_text(map['no_show_allowed_from']) ?? '')
              ?.toLocal(),
    );
  }

  /// Parses `{success, data: [...]}` (or a bare list). Bad rows are skipped.
  static List<DriverFoodOrder> listFromResponse(dynamic res) {
    final map = JsonParse.toMap(res);
    final raw = map != null ? map['data'] : res;
    if (raw is! List) return const [];
    return raw.map(fromJson).whereType<DriverFoodOrder>().toList();
  }

  static String? _text(dynamic value) {
    if (value is Map || value is List) return null;
    final s = value?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  /// A user id, or null. Zero and negatives are treated as absent: the API
  /// has served `0` for an unset relation, and `calleeId: 0` reaches
  /// `/calls/initiate` as a valid-looking request that can only 403.
  static int? _positiveId(dynamic value) {
    final id = JsonParse.toInt(value);
    return (id != null && id > 0) ? id : null;
  }
}

/// Restaurant pickup code (Phase 10 system dispatch): checked at start.
class FoodPickupCode {
  FoodPickupCode._();

  static const String invalidCode = 'INVALID_PICKUP_OTP';

  /// True when [error] is the API's 422 INVALID_PICKUP_OTP.
  static bool isInvalid(Object error) {
    if (error is! AppException) return false;
    final details = JsonParse.toMap(error.details);
    final code = details?['code']?.toString();
    return (code != null && code.isNotEmpty ? code : error.code) == invalidCode;
  }
}

/// Why `POST /api/driver/orders/{id}/complete` refused a gift delivery.
enum GiftDeliveryCodeError {
  /// 422 INVALID_DELIVERY_OTP and no code was sent: ask the recipient.
  required,

  /// 422 INVALID_DELIVERY_OTP for a code that was sent: wrong code.
  invalid,

  /// 429 DELIVERY_OTP_LOCKED: 5 wrong codes in 15 minutes.
  locked,

  /// 422 DELIVERY_PROOF_REQUIRED: the photo at the door is missing.
  proofRequired,
}

class GiftDeliveryCode {
  GiftDeliveryCode._();

  static const int length = 4;
  static const String invalidCode = 'INVALID_DELIVERY_OTP';
  static const String lockedCode = 'DELIVERY_OTP_LOCKED';

  /// No code has been issued for this order yet. For an ordinary order the
  /// rider has to ask for one before the customer has anything to read out,
  /// so this is "tap ask for code", not "wrong code".
  static const String notIssuedCode = 'DELIVERY_CODE_NOT_ISSUED';

  /// The API will not accept the completion without a photo at the door.
  static const String proofRequiredCode = 'DELIVERY_PROOF_REQUIRED';

  /// Wrong tries allowed by the API before [GiftDeliveryCodeError.locked]
  /// (`RateLimiter::tooManyAttempts(..., 5)`, 15-minute window). The API
  /// does not return a remaining count.
  static const int maxAttempts = 5;

  static final RegExp _fourDigits = RegExp(r'^\d{4}$');

  static bool isWellFormed(String? code) =>
      code != null && _fourDigits.hasMatch(code.trim());

  /// Maps a completion error to a delivery-code state, or null when the
  /// error has nothing to do with the delivery code.
  static GiftDeliveryCodeError? classify(
    Object error, {
    required bool codeWasSent,
  }) {
    if (error is! AppException) return null;
    final code = _codeOf(error);
    if (code == lockedCode) return GiftDeliveryCodeError.locked;
    // Nothing to type yet: the rider must ask for a code first. Treated as
    // `required` so the entry opens rather than reporting a wrong code the
    // rider never sent.
    if (code == notIssuedCode) return GiftDeliveryCodeError.required;
    if (code == proofRequiredCode) return GiftDeliveryCodeError.proofRequired;
    if (code == invalidCode) {
      return codeWasSent
          ? GiftDeliveryCodeError.invalid
          : GiftDeliveryCodeError.required;
    }
    return null;
  }

  static String? _codeOf(AppException error) {
    final details = JsonParse.toMap(error.details);
    final fromBody = details?['code']?.toString();
    if (fromBody != null && fromBody.isNotEmpty) return fromBody;
    return error.code;
  }
}
