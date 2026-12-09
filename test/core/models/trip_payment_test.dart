import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/parcel_extras.dart';
import 'package:hudhud_delivery_driver/core/models/trip_payment.dart';

void main() {
  group('TripPayment.forFood', () {
    test('cash_on_delivery collects the full total', () {
      final p = TripPayment.forFood(
        paymentMethod: 'cash_on_delivery',
        totalAmount: 450,
        currency: 'ETB',
      );
      expect(p.kind, TripPaymentKind.collectAtDropoff);
      expect(p.amount, 450);
    });

    /// The old card fell through to "Paid online - nothing to collect" here.
    test('a cash order with no total is still cash, just without a number', () {
      final p = TripPayment.forFood(paymentMethod: 'cash_on_delivery');
      expect(p.isCash, isTrue);
      expect(p.amount, isNull);
    });

    test('electronic methods are paid', () {
      for (final m in ['wallet', 'card', 'ebirr', 'telebirr', 'qpay']) {
        expect(
          TripPayment.forFood(paymentMethod: m, totalAmount: 300).kind,
          TripPaymentKind.nothingToCollect,
          reason: m,
        );
      }
    });

    test('no method says nothing rather than guessing "paid"', () {
      expect(TripPayment.forFood().kind, TripPaymentKind.unknown);
    });
  });

  group('TripPayment.forParcel with the API collection block', () {
    test('uses the real amount (goods + fee on merchant COD)', () {
      final p = TripPayment.forParcel({
        'payment': {'method': 'cash', 'amount': 180, 'status': 'pending'},
        'collection': {
          'cash': true,
          'required': true,
          'timing': 'dropoff',
          'amount': 1180,
          'currency': 'ETB',
        },
      });
      expect(p.kind, TripPaymentKind.collectAtDropoff);
      expect(p.amount, 1180);
    });

    test('settled cash is nothing to collect', () {
      final p = TripPayment.forParcel({
        'collection': {'cash': true, 'required': false, 'timing': 'pickup'},
      });
      expect(p.kind, TripPaymentKind.nothingToCollect);
    });

    test('sender-pays-at-pickup still owed is collected at pickup', () {
      final p = TripPayment.forParcel({
        'collection': {
          'cash': true,
          'required': true,
          'timing': 'pickup',
          'amount': 240,
        },
      });
      expect(p.kind, TripPaymentKind.collectAtPickup);
      expect(p.amount, 240);
    });

    test('prepaid', () {
      final p = TripPayment.forParcel({
        'collection': {'cash': false, 'required': false, 'timing': 'prepaid'},
      });
      expect(p.kind, TripPaymentKind.nothingToCollect);
    });
  });

  group('TripPayment.forParcel without the collection block', () {
    test(
      'cash parcel: cash, but no amount (payment.amount is the fee only)',
      () {
        final p = TripPayment.forParcel({
          'payment': {'method': 'cash', 'amount': 180, 'status': 'pending'},
        });
        expect(p.kind, TripPaymentKind.collectAtDropoff);
        expect(p.amount, isNull);
      },
    );

    test('street pickup: payment.amount is what is collected', () {
      final p = TripPayment.forParcel({
        'payment': {
          'method': 'cash_on_delivery',
          'amount': 120,
          'status': 'pending',
        },
      }, isStreetPickup: true);
      expect(p.amount, 120);
    });

    test('paid cash parcel is nothing to collect', () {
      final p = TripPayment.forParcel({
        'payment': {'method': 'cash', 'amount': 180, 'status': 'completed'},
      });
      expect(p.kind, TripPaymentKind.nothingToCollect);
    });

    test('wallet parcel is paid', () {
      final p = TripPayment.forParcel({
        'payment': {'method': 'wallet', 'amount': 180, 'status': 'completed'},
      });
      expect(p.kind, TripPaymentKind.nothingToCollect);
    });

    test('sender already paid at pickup: do not ask again at the door', () {
      final extras = ParcelExtras.fromResponse({
        'data': {
          'id': 7,
          'version': 2,
          'payment_timing': 'pickup',
          'collect_at_pickup': {
            'amount': 240,
            'currency': 'ETB',
            'collected': true,
          },
        },
      });
      final p = TripPayment.forParcel({
        'payment': {'method': 'cash', 'amount': 180, 'status': 'pending'},
      }, extras: extras);
      expect(p.kind, TripPaymentKind.nothingToCollect);
    });

    test('sender has not paid at pickup yet: collect at pickup', () {
      final extras = ParcelExtras.fromResponse({
        'data': {
          'id': 7,
          'version': 2,
          'payment_timing': 'pickup',
          'collect_at_pickup': {'amount': 240, 'collected': false},
        },
      });
      final p = TripPayment.forParcel({
        'payment': {'method': 'cash', 'status': 'pending'},
      }, extras: extras);
      expect(p.kind, TripPaymentKind.collectAtPickup);
      expect(p.amount, 240);
    });
  });
}
