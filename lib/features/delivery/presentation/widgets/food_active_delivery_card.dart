import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/core/models/trip_payment.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/utils/driver_error_messages.dart';
import 'package:hudhud_delivery_driver/core/utils/phone_launcher.dart';
import 'package:hudhud_delivery_driver/core/widgets/payment_confirmation.dart';
import 'package:hudhud_delivery_driver/features/calls/call_presenter.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/food_order_detail_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/slide_to_confirm_button.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/trip_payment_badge.dart';

/// Where the rider is on a food order: the same four stops a parcel has.
enum FoodTripStep { toRestaurant, atRestaurant, toCustomer, atCustomer }

FoodTripStep foodTripStepOf(DriverFoodOrder order) {
  if (order.canStart) {
    return order.arrivedAtPickup
        ? FoodTripStep.atRestaurant
        : FoodTripStep.toRestaurant;
  }
  return order.arrivedAtDropoff
      ? FoodTripStep.atCustomer
      : FoodTripStep.toCustomer;
}

bool _beforePickup(FoodTripStep step) =>
    step == FoodTripStep.toRestaurant || step == FoodTripStep.atRestaurant;

/// The stop the rider is heading to, for Directions.
Uri? foodTripMapsUri(DriverFoodOrder order) {
  final toRestaurant = _beforePickup(foodTripStepOf(order));
  final url = toRestaurant ? order.pickupMapUrl : order.dropoffMapUrl;
  final parsed = url == null ? null : Uri.tryParse(url);
  if (parsed != null) return parsed;
  final lat = toRestaurant ? order.pickupLatitude : order.deliveryLatitude;
  final lng = toRestaurant ? order.pickupLongitude : order.deliveryLongitude;
  if (lat == null || lng == null) return null;
  return Uri.parse(
    'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng',
  );
}

Future<void> _openMaps(DriverFoodOrder order) async {
  final uri = foodTripMapsUri(order);
  if (uri == null) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// The orange "Navigate" strip at the top of the home map, food version of
/// the parcel one.
class FoodNavigateBanner extends StatelessWidget {
  const FoodNavigateBanner({super.key, required this.order});

  final DriverFoodOrder order;

  @override
  Widget build(BuildContext context) {
    final step = foodTripStepOf(order);
    final (IconData icon, String key) = switch (step) {
      FoodTripStep.toRestaurant => (Icons.directions, 'gift.trip_nav_to_restaurant'),
      FoodTripStep.atRestaurant => (Icons.storefront, 'gift.trip_nav_at_restaurant'),
      FoodTripStep.toCustomer => (Icons.navigation, 'gift.trip_nav_to_customer'),
      FoodTripStep.atCustomer => (Icons.home_outlined, 'gift.trip_nav_at_customer'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.orange.shade700,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  key.tr(),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
              if (foodTripMapsUri(order) != null)
                IconButton(
                  onPressed: () => _openMaps(order),
                  icon: const Icon(Icons.open_in_new,
                      color: Colors.white, size: 20),
                  tooltip: 'gift.trip_directions'.tr(),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The home map's bottom card for a food order, laid out like the parcel
/// active-delivery card: one big step at a time.
///
///   going to the restaurant  → I'm at the restaurant
///   at the restaurant        → (pay the store) → Picked up, start delivery
///   on the way               → I'm at the customer
///   at the customer          → slide to complete (code / photo screen),
///                              "Customer didn't come" after 10 minutes
class FoodActiveDeliveryCard extends StatefulWidget {
  const FoodActiveDeliveryCard({
    super.key,
    required this.order,
    required this.onChanged,
    required this.onFinished,
    required this.onRefresh,
    this.otherOrders = 0,
    this.onOpenOthers,
    this.arriveOrder,
    this.startOrder,
    this.payAtPickup,
    this.confirmPayment,
    this.reportNoShow,
    this.openDetails,
  });

  final DriverFoodOrder order;

  /// The order after a step, shown at once while the home page reloads.
  final ValueChanged<DriverFoodOrder> onChanged;

  /// Delivered, no-show or released: the order is no longer the rider's.
  final VoidCallback onFinished;

  /// Reload from the server (after an error the order may have changed).
  final VoidCallback onRefresh;

  final int otherOrders;
  final VoidCallback? onOpenOthers;

  // Overridable for tests; default to ApiService.
  final Future<Map<String, dynamic>> Function(int, String)? arriveOrder;
  final StartFoodOrder? startOrder;
  final Future<Map<String, dynamic>> Function(int)? payAtPickup;
  final Future<bool> Function(BuildContext)? confirmPayment;
  final Future<Map<String, dynamic>> Function(int)? reportNoShow;

  /// The food order screen: completion (code / photo), release, return
  /// code. Returns true when the order was finished there.
  final Future<bool?> Function(BuildContext, DriverFoodOrder)? openDetails;

  @override
  State<FoodActiveDeliveryCard> createState() => _FoodActiveDeliveryCardState();
}

class _FoodActiveDeliveryCardState extends State<FoodActiveDeliveryCard> {
  bool _busy = false;
  bool _needPickupCode = false;
  Timer? _noShowTimer;

  DriverFoodOrder get _order => widget.order;

  @override
  void initState() {
    super.initState();
    _scheduleNoShowUnlock();
  }

  @override
  void didUpdateWidget(covariant FoodActiveDeliveryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order.noShowAllowedFrom != _order.noShowAllowedFrom) {
      _scheduleNoShowUnlock();
    }
  }

  @override
  void dispose() {
    _noShowTimer?.cancel();
    super.dispose();
  }

  /// Rebuild when "Customer didn't come" unlocks.
  void _scheduleNoShowUnlock() {
    _noShowTimer?.cancel();
    final from = _order.noShowAllowedFrom;
    if (from == null) return;
    final wait = from.difference(DateTime.now());
    if (wait.isNegative) return;
    _noShowTimer = Timer(wait + const Duration(seconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  void _snack(String message, {bool error = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      _snack(
        DriverErrorMessages.message(e, fallbackKey: 'gift.action_failed'),
        error: true,
      );
      widget.onRefresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _arrive(String stop) => _run(() async {
        final arrive =
            widget.arriveOrder ?? getIt<ApiService>().arriveFoodOrder;
        await arrive(_order.id, stop);
        if (!mounted) return;
        widget.onChanged(_order.markArrived(stop));
        _snack('gift.arrived_done'.tr());
      });

  Future<void> _payStore() async {
    final confirm = widget.confirmPayment ?? confirmPaymentWithAppLock;
    if (!await confirm(context) || !mounted) return;
    await _run(() async {
      final pay = widget.payAtPickup ?? getIt<ApiService>().payStoreAtPickup;
      await pay(_order.id);
      if (!mounted) return;
      widget.onChanged(_order.markPickupPaid());
    });
  }

  Future<String?> _askPickupCode() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('gift.trip_pickup_code_title'.tr()),
        content: TextField(
          key: const ValueKey('food-trip-pickup-code'),
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 4,
          decoration:
              InputDecoration(hintText: 'gift.trip_pickup_code_hint'.tr()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('gift.release_cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text('gift.trip_pickup_code_confirm'.tr()),
          ),
        ],
      ),
    );
  }

  Future<void> _start() async {
    String? pickupCode;
    if (_order.pickupOtpRequired || _needPickupCode) {
      pickupCode = await _askPickupCode();
      if (!mounted || pickupCode == null || pickupCode.isEmpty) return;
      if (!GiftDeliveryCode.isWellFormed(pickupCode)) {
        _snack('gift.code_format'.tr(), error: true);
        return;
      }
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final start = widget.startOrder ?? getIt<ApiService>().startFoodOrder;
      await start(_order.id, pickupOtp: pickupCode);
      if (!mounted) return;
      widget.onChanged(
        _order.withStatus('in_transit', newNextAction: 'complete'),
      );
      _snack('gift.started'.tr());
    } catch (e) {
      if (!mounted) return;
      _snack(
        FoodPickupCode.isInvalid(e)
            ? (pickupCode == null
                ? 'dispatch_offer.pickup_code_required'.tr()
                : 'dispatch_offer.pickup_code_invalid'.tr())
            : DriverErrorMessages.message(e, fallbackKey: 'gift.action_failed'),
        error: true,
      );
      if (FoodPickupCode.isInvalid(e)) {
        // The API wants a code this order did not announce: ask next time.
        _needPickupCode = true;
      } else {
        widget.onRefresh();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _defaultOpenDetails(
      BuildContext context, DriverFoodOrder order) {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => FoodOrderDetailPage(order: order),
      ),
    );
  }

  /// More / slide to complete: the food order screen, which already holds
  /// the code, photo and "customer can't show the code" rules.
  Future<void> _openDetails() async {
    final open = widget.openDetails ?? _defaultOpenDetails;
    final done = await open(context, _order);
    if (!mounted) return;
    if (done == true) {
      widget.onFinished();
    } else {
      widget.onRefresh();
    }
  }

  Future<void> _noShow() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('gift.no_show_title'.tr()),
        content: Text('gift.no_show_prompt'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('gift.release_cancel'.tr()),
          ),
          TextButton(
            key: const ValueKey('food-trip-no-show-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'gift.no_show_confirm'.tr(),
              style: TextStyle(color: Colors.red.shade700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      final report =
          widget.reportNoShow ?? getIt<ApiService>().reportFoodNoShow;
      await report(_order.id);
      if (!mounted) return;
      _snack('gift.no_show_done'.tr());
      widget.onFinished();
    });
  }

  Future<void> _call(bool restaurant) async {
    final calleeId = _order.customerUserId;
    if (!restaurant && !_order.isGift && calleeId != null) {
      await startOutgoingCall(
        context,
        calleeId: calleeId,
        displayName: _order.contactName,
      );
      return;
    }
    final ok = await PhoneLauncher.call(
      restaurant ? _order.pickupPhone : _order.contactPhone,
    );
    if (!ok && mounted) _snack('gift.no_phone'.tr(), error: true);
  }

  /// Cash or paid, kept in front of the rider for the whole trip. A cash
  /// order whose total is missing still says "Cash order" (it used to fall
  /// through to "Paid online - nothing to collect").
  Widget? _paymentBadge() {
    final payment = TripPayment.forFood(
      paymentMethod: _order.paymentMethod,
      totalAmount: _order.totalAmount,
      currency: _order.currency,
    );
    if (payment.isCash) {
      return TripPaymentBadge.cash(
        title: 'dispatch_offer.cash'.tr(),
        detail: payment.amount == null
            ? null
            : 'gift.trip_cash'.tr(namedArgs: {
                'amount': _money(payment.amount!, payment.currency),
              }),
      );
    }
    if (payment.kind == TripPaymentKind.nothingToCollect) {
      return TripPaymentBadge.paid(title: 'gift.trip_prepaid'.tr());
    }
    return null;
  }

  String _money(double amount, String? currency) =>
      '${amount.toStringAsFixed(2)} ${currency ?? ''}'.trim();

  ButtonStyle get _primaryStyle => ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.deepOrange.shade700,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      );

  Widget _primary(String key, String label, VoidCallback? onPressed) {
    return ElevatedButton(
      key: ValueKey(key),
      onPressed: _busy ? null : onPressed,
      style: _primaryStyle,
      child: _busy
          ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.deepOrange.shade700,
              ),
            )
          : Text(label),
    );
  }

  Widget _moreLink() => Center(
        child: TextButton.icon(
          key: const ValueKey('food-trip-more'),
          onPressed: _busy ? null : _openDetails,
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          icon: const Icon(Icons.more_horiz, size: 18),
          label: Text('gift.trip_more'.tr()),
        ),
      );

  Widget _noShowButton() {
    final from = _order.noShowAllowedFrom;
    final early = from != null && DateTime.now().isBefore(from);
    return Center(
      child: TextButton.icon(
        key: const ValueKey('food-trip-no-show'),
        onPressed: _busy || early ? null : _noShow,
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white60,
        ),
        icon: const Icon(Icons.person_off_outlined, size: 18),
        label: Text(
          early
              ? 'gift.no_show_wait'.tr(namedArgs: {
                  'time': DateFormat.Hm().format(from),
                })
              : 'gift.no_show_action'.tr(),
        ),
      ),
    );
  }

  List<Widget> _stepActions(FoodTripStep step) {
    switch (step) {
      case FoodTripStep.toRestaurant:
        // Parcel: Cancel + Arrive. Food: More (release lives there) + Arrive.
        return [
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('food-trip-more'),
                  onPressed: _busy ? null : _openDetails,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white70),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text('gift.trip_more'.tr()),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: _primary(
                  'food-trip-arrive-pickup',
                  'gift.trip_at_restaurant_button'.tr(),
                  () => _arrive('pickup'),
                ),
              ),
            ],
          ),
        ];
      case FoodTripStep.atRestaurant:
        final payFirst =
            _order.pickupPaymentRequired && !_order.pickupPaymentPaid;
        return [
          if (_order.waitingForFood) ...[
            const SizedBox(height: 8),
            _line('gift.trip_waiting_food'.tr()),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: payFirst
                ? _primary(
                    'food-trip-pay-store',
                    'gift.trip_pay_store_button'.tr(namedArgs: {
                      'amount': _money(
                        _order.pickupPaymentAmount,
                        _order.pickupPaymentCurrency.isEmpty
                            ? _order.currency
                            : _order.pickupPaymentCurrency,
                      ),
                    }),
                    _payStore,
                  )
                : _primary(
                    'food-trip-start',
                    'gift.trip_start_button'.tr(),
                    _start,
                  ),
          ),
          _moreLink(),
        ];
      case FoodTripStep.toCustomer:
        return [
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: _primary(
              'food-trip-arrive-dropoff',
              'gift.trip_at_customer_button'.tr(),
              () => _arrive('dropoff'),
            ),
          ),
          _moreLink(),
        ];
      case FoodTripStep.atCustomer:
        return [
          const SizedBox(height: 16),
          SlideToConfirmButton(
            key: const ValueKey('food-trip-complete'),
            label: 'gift.trip_slide_complete'.tr(),
            enabled: !_busy,
            backgroundColor: Colors.white,
            foregroundColor: Colors.deepOrange.shade800,
            thumbColor: Colors.deepOrange.shade700,
            thumbIconColor: Colors.white,
            onConfirmed: _openDetails,
          ),
          const SizedBox(height: 4),
          _noShowButton(),
        ];
    }
  }

  Widget _line(String text, {bool bold = false}) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: bold ? 15 : 12,
            fontWeight: bold ? FontWeight.w800 : FontWeight.normal,
            color: bold ? Colors.white : Colors.white.withValues(alpha: 0.9),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final step = foodTripStepOf(_order);
    final toRestaurant = _beforePickup(step);
    final status = switch (step) {
      FoodTripStep.toRestaurant => 'gift.trip_to_restaurant',
      FoodTripStep.atRestaurant => 'gift.trip_at_restaurant',
      FoodTripStep.toCustomer => 'gift.trip_to_customer',
      FoodTripStep.atCustomer => 'gift.trip_at_customer',
    };
    final callPhone = toRestaurant ? _order.pickupPhone : _order.contactPhone;
    final canCall = (callPhone != null && callPhone.isNotEmpty) ||
        (!toRestaurant && !_order.isGift && _order.customerUserId != null);

    return Material(
      key: const ValueKey('food-trip-card'),
      elevation: 8,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.orange.shade700, Colors.deepOrange.shade700],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.fastfood, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'gift.trip_title'.tr(),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.95),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (canCall)
                    IconButton(
                      key: const ValueKey('food-trip-call'),
                      onPressed: () => _call(toRestaurant),
                      icon: const Icon(Icons.call, color: Colors.white, size: 22),
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                      tooltip: toRestaurant
                          ? 'gift.trip_call_restaurant'.tr()
                          : 'gift.trip_call_customer'.tr(),
                    ),
                  if (foodTripMapsUri(_order) != null)
                    IconButton(
                      key: const ValueKey('food-trip-directions'),
                      onPressed: () => _openMaps(_order),
                      icon: const Icon(Icons.directions,
                          color: Colors.white, size: 22),
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                      tooltip: 'gift.trip_directions'.tr(),
                    ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        status.tr(),
                        key: const ValueKey('food-trip-status'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_order.contactName != null) ...[
                const SizedBox(height: 8),
                Text(
                  _order.contactName!,
                  style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.95)),
                ),
              ],
              if (_paymentBadge() case final badge?) ...[
                const SizedBox(height: 10),
                badge,
              ],
              const SizedBox(height: 4),
              _line('Order ${_order.displayNumber}', bold: true),
              if (_order.vendorName != null)
                _line('gift.trip_restaurant'
                    .tr(namedArgs: {'name': _order.vendorName!})),
              if (_order.pickupAddress != null)
                _line('gift.trip_pickup'
                    .tr(namedArgs: {'address': _order.pickupAddress!})),
              if (_order.deliveryAddress != null)
                _line('gift.trip_dropoff'
                    .tr(namedArgs: {'address': _order.deliveryAddress!})),
              if (_order.deliveryOtpRequired)
                _line('gift.trip_code_needed'.tr()),
              if (widget.otherOrders > 0 && widget.onOpenOthers != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: widget.onOpenOthers,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.zero,
                    ),
                    child: Text('gift.trip_other_orders'.tr(
                        namedArgs: {'count': '${widget.otherOrders}'})),
                  ),
                ),
              ..._stepActions(step),
            ],
          ),
        ),
      ),
    );
  }
}
