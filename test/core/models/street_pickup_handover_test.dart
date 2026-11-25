import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_otp.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';

void main() {
  group('streetPickupPaymentLabel (shown before the trip starts)', () {
    test('unpaid: tells the rider to collect at the drop-off', () {
      expect(
        streetPickupPaymentLabel({
          'payment': {'method': 'cash_on_delivery', 'amount': 120, 'currency': 'ETB'},
        }),
        allOf(startsWith('Collect '), endsWith(' at drop-off'), contains('120')),
      );
    });

    test('paid: says so', () {
      expect(
        streetPickupPaymentLabel({
          'payment': {'amount': '120.00', 'status': 'completed'},
        }),
        startsWith('Paid · '),
      );
    });

    test('falls back to the order total', () {
      expect(
        streetPickupPaymentLabel({'total_amount': 85}),
        contains('85'),
      );
    });

    test('nothing to say: null', () {
      expect(streetPickupPaymentLabel(const {}), isNull);
    });
  });

  group('street pickup delivery code flag', () {
    test('delivery_otp_required on a street pickup asks for the code', () {
      final row = {'is_street_pickup': true, 'delivery_otp_required': true};
      expect(DeliveryOtp.otpRequiredForDelivery(row), isTrue);
      expect(DeliveryOtp.fromDelivery(row)?.digitLength, 4);
    });

    test('the detail shape (service_type street_pickup) works too', () {
      final detail = {
        'service_type': 'street_pickup',
        'otp_required': true,
        'otp_digit_length': 4,
      };
      expect(DeliveryOtp.otpRequiredForDelivery(detail), isTrue);
      expect(DeliveryOtp.fromDelivery(detail)?.digitLength, 4);
    });

    test('delivery_otp_required on a non-street-pickup is not read here', () {
      expect(
        DeliveryOtp.otpRequiredForDelivery({'delivery_otp_required': true}),
        isFalse,
      );
    });
  });
}
