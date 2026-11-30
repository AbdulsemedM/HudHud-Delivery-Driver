import 'package:flutter/material.dart';

/// What riders may not carry. Shown at booking and at pickup.
const String prohibitedItemsLine =
    'Not allowed: weapons, drugs, cash, flammables, live animals.';

/// The rider confirms the item before the trip starts (tester report item 3).
///
/// Checked against the description and what can be seen from the outside:
/// sealed packages are not opened, which is what the privacy line says.
/// True only when the box was ticked and the rider pressed continue.
///
/// BRANCH PARCELS ASK A DIFFERENT QUESTION. A HudHud Express shipment has
/// already been screened and accepted at the counter, so asking the rider
/// whether it is contraband is a question somebody else has answered. What
/// nobody has checked at that point is whether the rider is leaving with
/// ALL of it and whether it is already damaged — which is exactly what a
/// missing-items or damage claim turns on later. Same dialog, same tap, the
/// question that is still open.
Future<bool> confirmItemCheck(
  BuildContext context, {
  String? description,
  bool branchHandoff = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _ItemCheckDialog(
      description: description,
      branchHandoff: branchHandoff,
    ),
  );
  return result == true;
}

class _ItemCheckDialog extends StatefulWidget {
  const _ItemCheckDialog({this.description, this.branchHandoff = false});

  final String? description;
  final bool branchHandoff;

  @override
  State<_ItemCheckDialog> createState() => _ItemCheckDialogState();
}

class _ItemCheckDialogState extends State<_ItemCheckDialog> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final description = widget.description?.trim();
    final branch = widget.branchHandoff;
    return AlertDialog(
      title: Text(branch ? 'Check the parcel' : 'Check the item'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Package',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 2),
          Text(
            description == null || description.isEmpty
                ? 'No description given - ask the sender what it is.'
                : description,
            key: const ValueKey('item-check-description'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Text(
            branch
                ? 'Count every piece before you leave, and look for damage.'
                : prohibitedItemsLine,
            key: const ValueKey('item-check-warning'),
            style: TextStyle(
              fontSize: 13,
              color: branch ? Colors.orange.shade900 : Colors.red.shade700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            branch
                ? 'Report anything missing or damaged to the teller now, not later.'
                : 'Check from the outside - do not open sealed packages.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('item-check-box'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _checked,
            onChanged: (v) => setState(() => _checked = v ?? false),
            title: Text(
              branch
                  ? 'I have every piece and nothing is damaged'
                  : "The item matches the description and isn't a prohibited item",
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Back'),
        ),
        FilledButton(
          key: const ValueKey('item-check-continue'),
          onPressed: _checked ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
