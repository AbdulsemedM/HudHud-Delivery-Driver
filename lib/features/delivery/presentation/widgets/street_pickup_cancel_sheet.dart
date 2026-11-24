import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';

/// Asks why a street pickup is being cancelled. Returns null if the rider
/// keeps the order.
///
/// The reason goes to the server (and into the customer's SMS record), so a
/// cancellation is explainable afterwards instead of being a bare event.
Future<({StreetPickupCancelReason reason, String note})?>
    showStreetPickupCancelSheet(BuildContext context) {
  return showModalBottomSheet<({StreetPickupCancelReason reason, String note})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _StreetPickupCancelSheet(),
  );
}

class _StreetPickupCancelSheet extends StatefulWidget {
  const _StreetPickupCancelSheet();

  @override
  State<_StreetPickupCancelSheet> createState() =>
      _StreetPickupCancelSheetState();
}

class _StreetPickupCancelSheetState extends State<_StreetPickupCancelSheet> {
  StreetPickupCancelReason? _reason;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needsNote = _reason == StreetPickupCancelReason.other;
    final canConfirm =
        _reason != null && (!needsNote || _note.text.trim().isNotEmpty);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Cancel this street pickup?',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'The order is cancelled and the customer gets an SMS. '
            'If they already paid, contact support instead.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 12),
          for (final reason in StreetPickupCancelReason.values)
            RadioListTile<StreetPickupCancelReason>(
              value: reason,
              groupValue: _reason,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(reason.label),
              onChanged: (value) => setState(() => _reason = value),
            ),
          TextField(
            controller: _note,
            maxLength: 500,
            maxLines: 2,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: needsNote ? 'What happened? (required)' : 'Note (optional)',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Keep order'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                  ),
                  onPressed: canConfirm
                      ? () => Navigator.of(context)
                          .pop((reason: _reason!, note: _note.text.trim()))
                      : null,
                  child: const Text('Cancel order'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
