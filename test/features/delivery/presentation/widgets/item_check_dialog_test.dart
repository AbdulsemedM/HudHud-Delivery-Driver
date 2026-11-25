import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/item_check_dialog.dart';

void main() {
  Future<bool?> open(WidgetTester tester, {String? description}) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              result = await confirmItemCheck(context, description: description);
            },
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('shows the description and needs the tick to continue',
      (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              result = await confirmItemCheck(
                context,
                description: 'Two pairs of shoes',
              );
            },
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.text('Two pairs of shoes'), findsOneWidget);
    expect(find.text(prohibitedItemsLine), findsOneWidget);

    // Continue is disabled until the box is ticked.
    await tester.tap(find.byKey(const ValueKey('item-check-continue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('item-check-box')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('item-check-box')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('item-check-continue')));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('no description: tells the rider to ask', (tester) async {
    await open(tester);
    expect(
      find.text('No description given - ask the sender what it is.'),
      findsOneWidget,
    );
  });

  testWidgets('Back returns false', (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              result = await confirmItemCheck(context, description: 'x');
            },
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
