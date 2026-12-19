import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/workspace_split.dart';

void main() {
  testWidgets('narrow inspector minimum preserves the main workspace',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(620, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const inspector = Key('narrow-inspector');

    await tester.pumpWidget(const MaterialApp(
        home: WorkspaceSplit(
      initialWidth: 390,
      minimumWidth: 280,
      children: [
        Expanded(child: SizedBox()),
        SizedBox(key: inspector),
      ],
    )));

    expect(tester.getSize(find.byKey(inspector)).width, 280);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'nested panels resize independently and restore after window changes',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const left = Key('sidebar');
    const right = Key('inspector');
    await tester.pumpWidget(const MaterialApp(
        home: WorkspaceSplit(
      leading: true,
      initialWidth: 285,
      children: [
        SizedBox(key: left),
        Expanded(
            child: WorkspaceSplit(initialWidth: 390, children: [
          Expanded(child: SizedBox()),
          SizedBox(key: right),
        ])),
      ],
    )));
    double width(Key key) => tester.getSize(find.byKey(key)).width;
    Offset divider(Key key) => key == left
        ? tester.getCenter(find.byKey(key)) + Offset(width(key) / 2, 0)
        : tester.getCenter(find.byKey(key)) - Offset(width(key) / 2, 0);
    await tester.dragFrom(divider(left), const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(width(left), 365);
    expect(width(right), 390);
    await tester.dragFrom(divider(right), const Offset(-70, 0));
    await tester.pumpAndSettle();
    expect(width(right), 460);
    expect(width(left), 365);
    tester.view.physicalSize = const Size(960, 600);
    await tester.pumpAndSettle();
    expect(width(left), 340);
    expect(width(right), 350);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    expect(width(left), 365);
    expect(width(right), 460);
    await tester.tapAt(divider(right));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(width(right), 476);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(width(right), 390);
    await tester.tapAt(divider(left));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(divider(left));
    await tester.pumpAndSettle();
    expect(width(left), 285);
    expect(tester.takeException(), isNull);
  });
}
