import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/trip_payment_badge.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(
      backgroundColor: Colors.deepOrange,
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  testWidgets('cash shows the title and what to collect', (tester) async {
    await tester.pumpWidget(
      host(
        const TripPaymentBadge.cash(
          title: 'CASH ON DELIVERY',
          detail: 'Collect ETB 450.00 from the customer',
        ),
      ),
    );

    expect(find.byKey(const ValueKey('trip-payment-cash')), findsOneWidget);
    expect(find.text('CASH ON DELIVERY'), findsOneWidget);
    expect(find.text('Collect ETB 450.00 from the customer'), findsOneWidget);
    expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
  });

  testWidgets('paid is a single quiet line', (tester) async {
    await tester.pumpWidget(
      host(const TripPaymentBadge.paid(title: 'Paid — nothing to collect')),
    );

    expect(find.byKey(const ValueKey('trip-payment-paid')), findsOneWidget);
    expect(find.text('Paid — nothing to collect'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });
}
