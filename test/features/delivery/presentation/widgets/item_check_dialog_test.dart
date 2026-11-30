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

  testWidgets('a branch parcel is asked about pieces and damage, not contraband',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () => confirmItemCheck(
              context,
              description: 'MEDICINE',
              branchHandoff: true,
            ),
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    // HudHud Express screened it at the counter, so the prohibited-items
    // question has already been answered by somebody else.
    expect(find.text(prohibitedItemsLine), findsNothing);
    expect(find.text('Check the parcel'), findsOneWidget);
    expect(
      find.text('Count every piece before you leave, and look for damage.'),
      findsOneWidget,
    );
    expect(
      find.text('I have every piece and nothing is damaged'),
      findsOneWidget,
    );
  });

  testWidgets('an ordinary pickup still asks about prohibited items',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () => confirmItemCheck(context, description: 'Shoes'),
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.text(prohibitedItemsLine), findsOneWidget);
    expect(find.text('Check the item'), findsOneWidget);
  });

  testWidgets('a branch parcel still needs the tick before continuing',
      (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              result = await confirmItemCheck(
                context,
                description: 'MEDICINE',
                branchHandoff: true,
              );
            },
            child: const Text('start'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    final continueButton = find.byKey(const ValueKey('item-check-continue'));
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('item-check-box')));
    await tester.pumpAndSettle();
    await tester.tap(continueButton);
    await tester.pumpAndSettle();

    expect(result, isTrue);
  });
}
