import 'package:flutter/material.dart';

/// The cash-or-paid reminder at the top of the active trip card.
///
/// Cash is a solid white panel that stands out on the orange card, so a rider
/// glancing at the phone on the way knows to collect before handing over.
/// Paid is a quiet translucent line.
///
/// Only icons the app already ships are used (payments_outlined, check_circle):
/// a Shorebird patch cannot add glyphs to the release's tree-shaken icon font.
class TripPaymentBadge extends StatelessWidget {
  const TripPaymentBadge.cash({super.key, required this.title, this.detail})
    : cash = true;

  const TripPaymentBadge.paid({super.key, required this.title})
    : cash = false,
      detail = null;

  final bool cash;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    if (!cash) {
      return Container(
        key: const ValueKey('trip-payment-paid'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const ValueKey('trip-payment-cash'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.shade700, width: 2),
      ),
      child: Row(
        children: [
          Icon(Icons.payments_outlined, color: Colors.green.shade800, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: Colors.green.shade900,
                  ),
                ),
                if (detail != null && detail!.isNotEmpty)
                  Text(
                    detail!,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.black87,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
