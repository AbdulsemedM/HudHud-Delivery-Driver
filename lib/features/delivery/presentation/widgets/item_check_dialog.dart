import 'package:flutter/material.dart';

/// What riders may not carry. Shown at booking and at pickup.
const String prohibitedItemsLine =
    'Not allowed: weapons, drugs, cash, flammables, live animals.';

/// The rider confirms the item before the trip starts (tester report item 3).
///
/// Checked against the description and what can be seen from the outside:
/// sealed packages are not opened, which is what the privacy line says.
/// True only when the box was ticked and the rider pressed continue.
Future<bool> confirmItemCheck(
  BuildContext context, {
  String? description,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _ItemCheckDialog(description: description),
  );
  return result == true;
}

class _ItemCheckDialog extends StatefulWidget {
  const _ItemCheckDialog({this.description});

  final String? description;

  @override
  State<_ItemCheckDialog> createState() => _ItemCheckDialogState();
}

class _ItemCheckDialogState extends State<_ItemCheckDialog> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final description = widget.description?.trim();
    return AlertDialog(
      title: const Text('Check the item'),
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
            prohibitedItemsLine,
            style: TextStyle(fontSize: 13, color: Colors.red.shade700),
          ),
          const SizedBox(height: 4),
          Text(
            'Check from the outside - do not open sealed packages.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('item-check-box'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _checked,
            onChanged: (v) => setState(() => _checked = v ?? false),
            title: const Text(
              "The item matches the description and isn't a prohibited item",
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
