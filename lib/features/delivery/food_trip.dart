import 'package:flutter/widgets.dart';

/// Hands an accepted food order to the home map.
///
/// Food orders run on the home screen like a parcel: route on the map and
/// one step at a time in the bottom card. Screens that accept or open an
/// order call [showOnHome]; the home page listens to [tick], reloads its
/// assigned orders and shows [focusedOrderId] first.
class FoodTrip {
  FoodTrip._();

  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  /// The order the rider last accepted or picked; shown first on the map
  /// when several are assigned.
  static int? focusedOrderId;

  static void focus(int? orderId) {
    if (orderId != null) focusedOrderId = orderId;
    tick.value++;
  }

  /// Back to the home map with [orderId] on it.
  static void showOnHome(NavigatorState navigator, {int? orderId}) {
    focus(orderId);
    navigator.popUntil((route) => route.isFirst);
  }
}
