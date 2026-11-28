import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/food_order_detail_page.dart';

/// Strings are asserted by translation key: no EasyLocalization is set up
/// here, so `.tr()` returns the key itself.
void main() {
  const inTransit = DriverFoodOrder(
    id: 42,
    orderNumber: 'ORD-HHD-45983991',
    status: 'in_transit',
    nextAction: 'complete',
    contactName: 'Omith Aja',
    contactPhone: '251964262406',
  );

  Widget subject({
    DriverFoodOrder order = inTransit,
    CompleteFoodOrder? completeOrder,
    Future<Map<String, dynamic>> Function(int)? releaseOrder,
    Future<Map<String, dynamic>> Function(int, String)? arriveOrder,
  }) {
    return MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => FoodOrderDetailPage(
                    order: order,
                    completeOrder: completeOrder,
                    releaseOrder: releaseOrder,
                    arriveOrder: arriveOrder,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester, Widget app) async {
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'DELIVERY_PROOF_REQUIRED shows the error and the photo row instead of '
      'failing silently', (tester) async {
    var calls = 0;
    await open(
      tester,
      subject(
        completeOrder: (id,
            {deliveryOtp, proofPhoto, customerUnavailableReason}) async {
          calls += 1;
          throw AppException(
            'Take a photo of where you left the order to complete this delivery.',
            code: 'DELIVERY_PROOF_REQUIRED',
            details: {'code': 'DELIVERY_PROOF_REQUIRED'},
          );
        },
      ),
    );

    expect(find.byKey(const ValueKey('food-order-take-photo')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('food-order-complete')));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.byKey(const ValueKey('food-order-complete-error')),
        findsOneWidget);
    expect(find.text('gift.photo_required'), findsOneWidget);
    expect(find.byKey(const ValueKey('food-order-take-photo')), findsOneWidget);
  });

  testWidgets('a picked-up order can be released after confirming',
      (tester) async {
    final released = <int>[];
    await open(
      tester,
      subject(releaseOrder: (id) async {
        released.add(id);
        return {'success': true};
      }),
    );

    await tester.tap(find.byKey(const ValueKey('food-order-release')));
    await tester.pumpAndSettle();
    // Picked up: the rider is told to take the food back first.
    expect(find.text('gift.release_prompt_picked_up'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('food-order-release-confirm')));
    await tester.pumpAndSettle();

    expect(released, [42]);
    expect(find.byType(FoodOrderDetailPage), findsNothing);
  });

  testWidgets('dismissing the release dialog keeps the order', (tester) async {
    var calls = 0;
    await open(
      tester,
      subject(releaseOrder: (id) async {
        calls += 1;
        return {};
      }),
    );

    await tester.tap(find.byKey(const ValueKey('food-order-release')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('gift.release_cancel'));
    await tester.pumpAndSettle();

    expect(calls, 0);
    expect(find.byType(FoodOrderDetailPage), findsOneWidget);
  });

  // Food delivery review, phase 3: directions, call the restaurant and the
  // "I'm here" step for the stop the rider is heading to.
  testWidgets('before pickup: directions and call go to the restaurant',
      (tester) async {
    final sent = <String>[];
    final order = DriverFoodOrder.fromJson({
      'id': 7,
      'status': 'accepted',
      'next_action': 'start',
      'pickup_phone': '+251911000111',
      'navigation': {
        'pickup': {'google_maps_url': 'https://maps.example/pickup'},
        'dropoff': {'google_maps_url': 'https://maps.example/dropoff'},
      },
    })!;
    await open(
      tester,
      subject(
        order: order,
        arriveOrder: (id, stop) async {
          sent.add('$id:$stop');
          return {'success': true};
        },
      ),
    );

    expect(find.text('gift.navigate_restaurant'), findsOneWidget);
    expect(find.text('gift.call_restaurant'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('food-order-arrived-pickup')));
    await tester.pumpAndSettle();

    expect(sent, ['7:pickup']);
    expect(find.byKey(const ValueKey('food-order-arrived-pickup')), findsNothing);
  });

  testWidgets('after pickup: directions to the customer, no restaurant call',
      (tester) async {
    final order = DriverFoodOrder.fromJson({
      'id': 8,
      'status': 'in_transit',
      'next_action': 'complete',
      'pickup_phone': '+251911000111',
      'arrived_at_dropoff_at': '2026-11-28T10:00:00Z',
      'navigation': {
        'dropoff': {'google_maps_url': 'https://maps.example/dropoff'},
      },
    })!;
    await open(tester, subject(order: order));

    expect(find.text('gift.navigate_customer'), findsOneWidget);
    expect(find.text('gift.call_restaurant'), findsNothing);
    // Already arrived: no second "I'm here".
    expect(find.byKey(const ValueKey('food-order-arrived-dropoff')), findsNothing);
  });
}
