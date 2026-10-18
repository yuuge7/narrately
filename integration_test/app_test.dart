import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:narrately/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('App boot and settings toggle', (WidgetTester tester) async {
    await app.main();
    await tester.pumpAndSettle();

    // The library is the home screen.
    expect(find.text('Search your library'), findsOneWidget);

    // Settings open from the gear in the top bar.
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Appearance'), findsWidgets);
    expect(find.text('Dark'), findsWidgets);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    // Give it a second to see it visually if we were watching
    await Future.delayed(const Duration(seconds: 2));

    await tester.tap(find.text('Follow system'));
    await tester.pumpAndSettle();

    // Back to the library.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('Search your library'), findsOneWidget);
  });
}
