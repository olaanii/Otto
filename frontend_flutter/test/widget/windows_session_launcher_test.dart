import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_launcher_composer.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_launcher.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_sidebar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar_widgets.dart';
import 'windows_desktop_ui_test.dart' show createTestApp;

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

  testWidgets('WindowsSessionSidebar renders nav actions and footer', (tester) async {
    bool openedSettings = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsSessionSidebar(userName: 'olani', onNewSession: () {}, onOpenRules: () {}, onOpenSettings: () => openedSettings = true),
      ),
    ));
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Slicing rules'), findsOneWidget);
    expect(find.textContaining('olani'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    expect(openedSettings, isTrue);
  });

  testWidgets('WindowsSessionSidebar groups and selects sessions', (tester) async {
    LauncherSessionItem? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsSessionSidebar(
          userName: 'olani',
          sessions: const [
            LauncherSessionItem(id: 's1', title: 'DAG model', subtitle: 'otto · feat/dag-model', isRunning: true),
            LauncherSessionItem(id: 's2', title: 'Rebase onto main', subtitle: 'tally · main', group: 'Yesterday', timeLabel: '1d'),
          ],
          onSelectSession: (s) => selected = s,
          onNewSession: () {},
          onOpenRules: () {},
          onOpenSettings: () {},
        ),
      ),
    ));
    expect(find.text('Sessions'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    await tester.tap(find.text('DAG model'));
    expect(selected?.id, 's1');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Rebase');
    await tester.pump();
    expect(find.text('DAG model'), findsNothing);
    expect(find.text('Rebase onto main'), findsOneWidget);
  });

  testWidgets('WindowsSessionLauncher selects repository and base branch', (tester) async {
    String? branch;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WindowsSessionLauncher(
      recentRepos: const ['otto'], onSelectRepo: (_) {}, onSelectBranch: (b) => branch = b, onBrowseFolder: () {},
    ))));
    expect(find.text('Choose repository'), findsOneWidget);
    expect(find.text('Needed to start'), findsOneWidget);
    await tester.tap(find.text('Choose base branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main'));
    expect(branch, 'main');
  });

  testWidgets('WindowsSessionLauncher renders Ready to slice rows and Slice action', (tester) async {
    LauncherRepoStatus? sliced;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WindowsSessionLauncher(
      readyRepos: const [
        LauncherRepoStatus(name: 'otto_ui', path: '/otto', changeCount: 4, additions: 52, deletions: 9),
        LauncherRepoStatus(name: 'tally', path: '/tally'),
      ],
      onSelectRepo: (_) {}, onSelectBranch: (_) {}, onSliceRepo: (r) => sliced = r, onBrowseFolder: () {},
    ))));
    expect(find.text('Ready to slice'), findsOneWidget);
    expect(find.text('4 changes · +52 −9'), findsOneWidget);
    expect(find.text('Up to date'), findsOneWidget);
    await tester.tap(find.text('Slice'));
    expect(sliced?.name, 'otto_ui');
    expect(find.byType(LauncherComposer), findsOneWidget);
  });

  testWidgets('LauncherComposer submits prompt and toggles Auto', (tester) async {
    String? prompt;
    bool autoToggled = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: LauncherComposer(
      activeModelName: 'Claude 3.5 Sonnet', availableModels: const [], isAutoEnabled: true,
      onBrowseFolder: () {}, onSubmitPrompt: (p) => prompt = p, onToggleAuto: () => autoToggled = true,
    ))));
    await tester.enterText(find.byType(TextField), 'slice auth changes');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(prompt, 'slice auth changes');
    await tester.tap(find.text('Auto'));
    expect(autoToggled, isTrue);
  });

  testWidgets('WindowsShellScreen Session Launcher mode renders and opens workspace in unified layout', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(createTestApp(child: const WindowsShellScreen(initialSessionLauncher: true)));
    await tester.pumpAndSettle();
    expect(find.byType(WindowsSessionSidebar), findsOneWidget);
    expect(find.byType(WindowsSessionLauncher), findsOneWidget);
    expect(find.text('New stack session'), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stacked PRs'));
    await tester.pumpAndSettle();
    expect(find.byType(WindowsSessionSidebar), findsOneWidget);
    expect(find.byType(WindowsSessionLauncher), findsNothing);
    expect(find.text('Stack'), findsOneWidget);
    expect(find.text('Commit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
