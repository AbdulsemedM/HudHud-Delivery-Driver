import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Paying the store at pickup, and the code that brings the money back.
///
/// TWO ACTIONS, OPPOSITE DIRECTIONS.
///
///   pay at pickup   the rider's money goes to the store and is HELD there
///                   until the delivery completes
///   return code     the delivery failed; the goods go back and the money
///                   comes back with them
///
/// WHY THE RETURN CODE IS SHOWN TO THE RIDER AND NOT ENTERED BY THEM. The
/// reversal takes money OUT of the store's wallet, so the store has to be the
/// one who acts — the party that loses money is the party that confirms.
/// Without that, a rider could claim a return that never happened and pull
/// their money back. So the rider reads the digits aloud and the store types
/// them into their own portal. A rider cannot complete a return alone, and
/// this screen deliberately gives them no way to.
///
/// This is the opposite of the DELIVERY handover code, where the response
/// never contains the digits because the customer reads them off their own
/// screen. Same mechanism, opposite direction, for the same reason each time:
/// whoever must not be able to act alone is the one who does not hold the code.
///
/// NO NEW ICONS. This app ships patches through Shorebird, and Flutter
/// tree-shakes MaterialIcons down to the set actually referenced at release.
/// One novel icon rewrites the font file and Shorebird then refuses the patch
/// for the whole app. Every icon here is already in the bundle.
class CodPickupActions extends StatelessWidget {
  const CodPickupActions({
    super.key,
    required this.amountLabel,
    required this.onPayAtPickup,
    required this.onRequestReturnCode,
    this.paidAtPickup = false,
    this.busy = false,
  });

  /// What the rider will pay the store, already formatted with its currency.
  final String amountLabel;

  final Future<void> Function() onPayAtPickup;
  final Future<void> Function() onRequestReturnCode;

  /// True once this order has been paid for, which swaps the pay button for
  /// the return action.
  final bool paidAtPickup;

  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  paidAtPickup ? Icons.handshake_outlined : Icons.store,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    paidAtPickup ? 'Paid to the store' : 'Pay the store',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  amountLabel,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              paidAtPickup
                  // Said plainly, because a rider watching their balance drop
                  // at pickup and not rise again until delivery will otherwise
                  // think they have lost money.
                  ? 'This is held by the store until you deliver. You get it '
                      'back from the order you collect.'
                  : 'Paid from your wallet now. The store holds it until you '
                      'deliver this order.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: 12),
            if (!paidAtPickup)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: busy ? null : () => onPayAtPickup(),
                  icon: const Icon(Icons.payments_rounded, size: 18),
                  label: Text(busy ? 'Working…' : 'Pay $amountLabel and collect'),
                ),
              )
            else
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : () => onRequestReturnCode(),
                  icon: const Icon(Icons.key, size: 18),
                  label: const Text('Returning this order'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The return code, shown once, to be read aloud to the store.
///
/// Deliberately has no "confirm" button. The rider cannot complete their own
/// return; the store enters this code in their own portal, and that is what
/// moves the money. A rider who could confirm it could claim a return that
/// never happened.
class ReturnCodeSheet extends StatelessWidget {
  const ReturnCodeSheet({
    super.key,
    required this.code,
    required this.amountLabel,
    this.expiresAt,
  });

  final String code;
  final String amountLabel;
  final String? expiresAt;

  static Future<void> show(
    BuildContext context, {
    required String code,
    required String amountLabel,
    String? expiresAt,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReturnCodeSheet(
        code: code,
        amountLabel: amountLabel,
        expiresAt: expiresAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.key, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Return code',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Give the goods back to the store, then read this code to them. '
              'They enter it on their own screen.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Center(
              child: SelectableText(
                // Spaced so it can be read aloud a digit at a time across a
                // counter, which is how it will actually be used.
                code.split('').join(' '),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Code copied')),
                  );
                },
                icon: const Icon(Icons.check_circle, size: 18),
                label: const Text('Copy'),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.info_outline, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'When the store enters it, $amountLabel comes back to '
                      'your wallet.'
                      '${expiresAt == null ? '' : ' This code is good for 24 hours.'}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
