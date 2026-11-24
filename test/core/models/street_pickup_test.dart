import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/street_pickup_cancel_sheet.dart';

void main() {
  group('PlaceResult', () {
    test('reads GET /driver/places/search', () {
      final results = PlaceResult.listFrom({
        'success': true,
        'source': 'google',
        'data': [
          {'name': 'Edna Mall', 'address': 'Edna Mall, Bole Rd, Addis Ababa', 'lat': 8.9966, 'lng': 38.788},
          {'name': 'Meskel Square', 'address': 'Kirkos, Addis Ababa', 'lat': '9.0105', 'lng': '38.7613'},
          {'name': 'no coordinates'},
        ],
      });

      expect(results, hasLength(2));
      expect(results.first.latitude, 8.9966);
      expect(results[1].latitude, closeTo(9.0105, 1e-9), reason: 'string numbers parse');
    });

    test('label does not repeat the name', () {
      const a = PlaceResult(name: 'Edna Mall', address: 'Edna Mall, Bole Rd', latitude: 0, longitude: 0);
      const b = PlaceResult(name: 'Meskel Square', address: 'Kirkos, Addis Ababa', latitude: 0, longitude: 0);
      expect(a.label, 'Edna Mall, Bole Rd');
      expect(b.label, 'Meskel Square, Kirkos, Addis Ababa');
    });
  });

  group('StreetPickupQuote', () {
    test('reads the quote and wallet check', () {
      final quote = StreetPickupQuote.fromJson({
        'success': true,
        'data': {
          'price': 96.41,
          'currency': 'ETB',
          'distance_km': 6.0,
          'duration_minutes': 15,
          'route': {'source': 'google_routes'},
          'price_source': 'server',
          'wallet': {'can_create': false, 'required_amount': 19.28, 'current_balance': 5, 'deficit': 14.28},
        },
      })!;

      expect(quote.price, 96.41);
      expect(quote.durationMinutes, 15);
      expect(quote.isApproximateRoute, isFalse);
      expect(quote.wallet!.canCreate, isFalse);
      expect(quote.wallet!.deficit, 14.28);
    });

    test('a straight-line route is flagged as approximate', () {
      final quote = StreetPickupQuote.fromJson({
        'data': {'price': 50, 'route': {'source': 'straight_line'}},
      })!;
      expect(quote.isApproximateRoute, isTrue);
      expect(quote.wallet, isNull);
    });

    test('no price, no quote', () {
      expect(StreetPickupQuote.fromJson({'data': {}}), isNull);
      expect(StreetPickupQuote.fromJson(null), isNull);
    });
  });

  test('cancel reasons match the API', () {
    expect(
      StreetPickupCancelReason.values.map((r) => r.code),
      ['customer_unavailable', 'customer_cancelled', 'wrong_address', 'item_problem', 'other'],
    );
  });

  testWidgets('cancel sheet needs a reason, and a note for "Other"', (tester) async {
    ({StreetPickupCancelReason reason, String note})? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => picked = await showStreetPickupCancelSheet(context),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    FilledButton confirm() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Cancel order'));
    expect(confirm().onPressed, isNull, reason: 'no reason yet');

    await tester.tap(find.text('Other'));
    await tester.pump();
    expect(confirm().onPressed, isNull, reason: '"Other" needs a note');

    await tester.enterText(find.byType(TextField), 'Customer changed mind at the gate');
    await tester.pump();
    expect(confirm().onPressed, isNotNull);

    await tester.tap(find.text('Customer not available'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel order'));
    await tester.pumpAndSettle();

    expect(picked?.reason, StreetPickupCancelReason.customerUnavailable);
    expect(picked?.note, 'Customer changed mind at the gate');
  });
}
