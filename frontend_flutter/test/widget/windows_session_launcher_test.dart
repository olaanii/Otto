import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
