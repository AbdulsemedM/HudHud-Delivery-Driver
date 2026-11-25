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
}
