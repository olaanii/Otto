import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_search.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_sidebar.dart';

const _sessions = <LauncherSessionItem>[
  LauncherSessionItem(
      id: 'one',
      title: 'First session',
      subtitle: 'otto · main',
      repositoryPath: 'C:/otto',
      branch: 'main'),
  LauncherSessionItem(
      id: 'two',
      title: 'Second session',
      subtitle: 'otto · feature',
      repositoryPath: 'C:/otto',
      branch: 'feature'),
  LauncherSessionItem(
      id: 'three',
      title: 'Third session',
      subtitle: 'other · main',
      repositoryPath: 'C:/other',
      branch: 'main'),
];

Widget _harness(ValueChanged<LauncherSessionItem?> onSelected) => MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                    onPressed: () async {
                      final selected = await showDialog<LauncherSessionItem>(
                        context: context,
                        builder: (_) => const WindowsSessionSearch(
                          sessions: _sessions,
                          currentRepositoryPath: 'C:/otto',
                          currentBranch: 'main',
                        ),
                      );
                      onSelected(selected);
                    },
                    child: const Text('Open search'),
                  ))),
    );

void main() {
  testWidgets('Ctrl+A selects the entire session query', (tester) async {
    await tester.pumpWidget(_harness((_) {}));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '東京 session');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    final controller =
        tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(controller.selection.start, 0);
    expect(controller.selection.end, controller.text.length);
  });
  testWidgets('keyboard selects and opens a filtered result', (tester) async {
    LauncherSessionItem? selected;
    await tester.pumpWidget(_harness((value) => selected = value));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'session');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected?.id, 'two');
  });

  testWidgets('scope filters use repository and branch metadata',
      (tester) async {
    await tester.pumpWidget(_harness((_) {}));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current repository'));
    await tester.pump();
    expect(find.text('First session'), findsOneWidget);
    expect(find.text('Second session'), findsOneWidget);
    expect(find.text('Third session'), findsNothing);
    await tester.tap(find.text('Current branch'));
    await tester.pump();
    expect(find.text('First session'), findsOneWidget);
    expect(find.text('Second session'), findsNothing);
    expect(find.text('1 match'), findsOneWidget);
  });

  testWidgets('search remains usable in a compact window', (tester) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_harness((_) {}));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField), 'no such session');
    await tester.pump();
    expect(find.text('No matching sessions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
