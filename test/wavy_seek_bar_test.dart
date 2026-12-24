import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/widgets/expressive.dart';

void main() {
  late List<double> seeks;
  double? scrub;

  Future<void> pumpBar(WidgetTester tester) async {
    seeks = [];
    scrub = null;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: StatefulBuilder(
            builder: (context, setState) => WavySeekBar(
              value: scrub ?? 0.1,
              playing: false,
              semanticValue: (value) => '${(value * 100).round()}%',
              onChanged: (value) => setState(() => scrub = value),
              onChangeEnd: (value) {
                seeks.add(value);
                setState(() => scrub = null);
              },
              onChangeCancel: () => setState(() => scrub = null),
            ),
          ),
        ),
      ),
    ));
  }

  testWidgets('a tap seeks', (tester) async {
    await pumpBar(tester);
    await tester.tap(find.byType(WavySeekBar));
    await tester.pumpAndSettle();
    expect(seeks.single, closeTo(0.5, 0.01));
    expect(scrub, isNull);
  });

  testWidgets('a drag seeks once, where it ends', (tester) async {
    await pumpBar(tester);
    await tester.drag(find.byType(WavySeekBar), const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(seeks.single, greaterThan(0.6));
    expect(scrub, isNull);
  });

  testWidgets('a cancelled touch lets go of the bar', (tester) async {
    await pumpBar(tester);
    final touch =
        await tester.startGesture(tester.getCenter(find.byType(WavySeekBar)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(scrub, isNotNull);

    await touch.cancel();
    await tester.pumpAndSettle();
    expect(seeks, isEmpty);
    expect(scrub, isNull);
  });

  testWidgets('screen readers get the value either side', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpBar(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Position in chapter')),
      matchesSemantics(
        label: 'Position in chapter',
        value: '10%',
        increasedValue: '15%',
        decreasedValue: '5%',
        isSlider: true,
        hasTapAction: true,
        hasScrollLeftAction: true,
        hasScrollRightAction: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    semantics.dispose();
  });
}
