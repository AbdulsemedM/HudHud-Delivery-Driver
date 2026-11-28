import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/food_active_delivery_card.dart';

/// Strings are asserted by translation key: no EasyLocalization is set up
/// here, so `.tr()` returns the key itself.
void main() {
  const accepted = DriverFoodOrder(
    id: 7,
    orderNumber: 'ORD-7',
    status: 'accepted',
    nextAction: 'start',
    contactName: 'Hana',
    contactPhone: '251911000000',
    vendorName: 'Burger House',
    pickupPhone: '251922000000',
    paymentMethod: 'cash_on_delivery',
    totalAmount: 450,
    currency: 'ETB',
  );

  /// Holds the order like the home page does: each step's result is fed
  /// back into the card.
  Widget host({
    required DriverFoodOrder start,
    required List<String> calls,
    void Function()? onFinished,
    Future<bool?> Function(BuildContext, DriverFoodOrder)? openDetails,
  }) {
    var order = start;
    return MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.bottomCenter,
            child: SingleChildScrollView(
              child: FoodActiveDeliveryCard(
                order: order,
                onChanged: (next) => setState(() => order = next),
                onFinished: onFinished ?? () {},
                onRefresh: () {},
                arriveOrder: (id, stop) async {
                  calls.add('arrive:$stop');
                  return {};
                },
                startOrder: (id, {pickupOtp}) async {
                  calls.add('start');
                  return {};
                },
                payAtPickup: (id) async {
                  calls.add('pay');
                  return {};
                },
                confirmPayment: (_) async => true,
                reportNoShow: (id) async {
                  calls.add('no-show');
                  return {};
                },
                openDetails: openDetails,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a food order goes through the parcel steps one at a time',
      (tester) async {
    final calls = <String>[];
    var finished = false;
    await tester.pumpWidget(host(
      start: accepted,
      calls: calls,
      onFinished: () => finished = true,
      openDetails: (_, order) async {
        calls.add('complete:${order.id}');
        return true;
      },
    ));

    expect(find.text('gift.trip_to_restaurant'), findsOneWidget);
    expect(find.byKey(const ValueKey('food-trip-start')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('food-trip-arrive-pickup')));
    await tester.pumpAndSettle();
    expect(find.text('gift.trip_at_restaurant'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('food-trip-start')));
    await tester.pumpAndSettle();
    expect(find.text('gift.trip_to_customer'), findsOneWidget);
    expect(find.byKey(const ValueKey('food-trip-complete')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('food-trip-arrive-dropoff')));
    await tester.pumpAndSettle();
    expect(find.text('gift.trip_at_customer'), findsOneWidget);

    // No-show stays locked for 10 minutes after arriving.
    final noShow = tester
        .widget<TextButton>(find.byKey(const ValueKey('food-trip-no-show')));
    expect(noShow.onPressed, isNull);

    final slider = find.byKey(const ValueKey('food-trip-complete'));
    expect(slider, findsOneWidget);
    await tester.dragFrom(
      tester.getTopLeft(slider) + const Offset(28, 28),
      Offset(tester.getSize(slider).width, 0),
    );
    await tester.pumpAndSettle();

    expect(calls, ['arrive:pickup', 'start', 'arrive:dropoff', 'complete:7']);
    expect(finished, isTrue);

    // Let the card's unlock timer run out (it only rebuilds the button).
    await tester.pump(const Duration(minutes: 11));
  });

  testWidgets('a store that must be paid at pickup is paid before start',
      (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(host(
      start: accepted.markArrived('pickup').copyForTest(
            pickupPaymentRequired: true,
            pickupPaymentAmount: 300,
          ),
      calls: calls,
    ));

    expect(find.byKey(const ValueKey('food-trip-start')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('food-trip-pay-store')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('food-trip-start')), findsOneWidget);
    expect(calls, ['pay']);
  });

  testWidgets('no-show is offered once the wait is over', (tester) async {
    final calls = <String>[];
    var finished = false;
    final atDoor = accepted
        .withStatus('in_transit', newNextAction: 'complete')
        .markArrived('dropoff')
        .copyForTest(
          noShowAllowedFrom:
              DateTime.now().subtract(const Duration(minutes: 1)),
        );
    await tester.pumpWidget(host(
      start: atDoor,
      calls: calls,
      onFinished: () => finished = true,
    ));

    await tester.tap(find.byKey(const ValueKey('food-trip-no-show')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('food-trip-no-show-confirm')));
    await tester.pumpAndSettle();

    expect(calls, ['no-show']);
    expect(finished, isTrue);
  });

  test('the restaurant position comes from navigation.pickup', () {
    final order = DriverFoodOrder.fromJson({
      'id': 9,
      'status': 'accepted',
      'navigation': {
        'pickup': {'latitude': 9.01, 'longitude': 38.76},
        'dropoff': {'latitude': 9.02, 'longitude': 38.77},
      },
    })!;
    expect(order.pickupLatitude, 9.01);
    expect(order.pickupLongitude, 38.76);
    expect(order.deliveryLatitude, 9.02);
    expect(foodTripStepOf(order), FoodTripStep.toRestaurant);
    expect(foodTripMapsUri(order).toString(), contains('9.01,38.76'));
  });
}

extension on DriverFoodOrder {
  DriverFoodOrder copyForTest({
    bool? pickupPaymentRequired,
    double? pickupPaymentAmount,
    DateTime? noShowAllowedFrom,
  }) =>
      DriverFoodOrder(
        id: id,
        orderNumber: orderNumber,
        status: status,
        nextAction: nextAction,
        contactName: contactName,
        contactPhone: contactPhone,
        vendorName: vendorName,
        pickupPhone: pickupPhone,
        paymentMethod: paymentMethod,
        totalAmount: totalAmount,
        currency: currency,
        arrivedAtPickup: arrivedAtPickup,
        arrivedAtDropoff: arrivedAtDropoff,
        pickupPaymentRequired: pickupPaymentRequired ?? this.pickupPaymentRequired,
        pickupPaymentAmount: pickupPaymentAmount ?? this.pickupPaymentAmount,
        noShowAllowedFrom: noShowAllowedFrom ?? this.noShowAllowedFrom,
      );
}
