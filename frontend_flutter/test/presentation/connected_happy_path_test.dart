import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/widgets/agent/connected_happy_path.dart';

void main() {
  registerDesignFonts();
  testWidgets('desktop keeps the four by two connected journey map readable',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ConnectedHappyPath()),
    ));
    await tester.pumpAndSettle();

    for (final title in [
      'Sign in and get ready',
      'Open the right workspace',
      'Ask Otto to check slice #43',
      'Run and review checks',
      'Approve the selected-hunk commit',
      'Review the publish preview',
      'Confirm branch outcomes',
      'Return to the updated stack',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.byIcon(Icons.arrow_forward), findsNWidgets(3));
    expect(find.byIcon(Icons.arrow_back), findsNWidgets(3));
    expect(
      find.textContaining('atomic-3-tests → atomic-2-diff'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow layout keeps journey direction and scope readable',
      (tester) async {
    tester.view.physicalSize = const Size(640, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      home: Scaffold(body: ConnectedHappyPath()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('01 → 04'), findsOneWidget);
    expect(find.textContaining('sample project and slice #43'), findsOneWidget);
    await captureDesign(tester, '11');
    expect(find.text('05 ← 08'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) =>
          widget is RichText &&
          widget.text.toPlainText() == 'REPO  Sample project / main'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((widget) =>
          widget is RichText &&
          widget.text
              .toPlainText()
              .contains('3 hunks / 2 files / 36 of 80 LOC')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
