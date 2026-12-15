import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/desktop_controls.dart';

void main() {
  testWidgets('desktop choices handle arrows, enter and escape',
      (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: ChoiceMenu(entries: const [
      (id: 'local', label: 'Local', icon: Icons.folder),
      (id: 'next', label: 'Other', icon: Icons.settings)
    ], value: 'local', onSelected: (id) => picked = id)))));
    await tester.tap(find.text('Local'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, 'next');
    await tester.tap(find.text('Local'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Other'), findsNothing);
    expect(picked, 'next');
  });
  testWidgets('disabled actions cannot be invoked with a click',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SurfaceAction(onPressed: null, child: Text('Run')))));
    expect(
        tester
            .getSemantics(find.byType(SurfaceAction))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isFalse);
  });
}
