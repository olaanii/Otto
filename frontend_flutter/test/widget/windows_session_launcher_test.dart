import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar_widgets.dart';

void main() {
  testWidgets('TitleModeSwitch toggles between Studio and Session Launcher', (tester) async {
    bool launcherMode = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TitleModeSwitch(isSessionLauncher: launcherMode, onChanged: (v) => launcherMode = v),
      ),
    ));
    await tester.tap(find.byTooltip('Studio Workspace'));
    expect(launcherMode, isFalse);
    await tester.tap(find.byTooltip('Session Launcher'));
    expect(launcherMode, isTrue);
  });

  testWidgets('WindowsTitleBar renders Session Launcher chrome from node 210:422', (tester) async {
    bool toggledSidebar = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: WindowsTitleBar(
          isSessionLauncher: true,
          sessionTitle: 'New stack session',
          onModeChanged: (_) {},
          onToggleSidebar: () => toggledSidebar = true,
        ),
      ),
    ));
    expect(find.text('New stack session'), findsOneWidget);
    expect(find.byTooltip('Command Palette'), findsOneWidget);
    await tester.tap(find.byTooltip('Toggle Sidebar'));
    expect(toggledSidebar, isTrue);
  });
}
