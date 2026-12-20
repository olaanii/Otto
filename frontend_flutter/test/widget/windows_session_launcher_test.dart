import 'package:otto_frontend/presentation/platform/windows/desktop_controls.dart'
    show SurfaceAction;
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_launcher_composer.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_launcher.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_sidebar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_search.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar_widgets.dart';
import 'windows_desktop_ui_test.dart' show createTestApp;

void main() {
  registerDesignFonts();
  testWidgets('TitleModeSwitch toggles between Studio and Session Launcher',
      (tester) async {
    bool launcherMode = true;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: TitleModeSwitch(
            isSessionLauncher: launcherMode,
            onChanged: (v) => launcherMode = v),
      ),
    ));
    await tester.tap(find.byTooltip('Studio Workspace'));
    expect(launcherMode, isFalse);
    await tester.tap(find.byTooltip('Session Launcher'));
    expect(launcherMode, isTrue);
  });

  testWidgets(
      'WindowsTitleBar renders Session Launcher chrome from node 210:422',
      (tester) async {
    bool toggledSidebar = false;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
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

  testWidgets(
      'WindowsSessionSidebar puts workspace views up top and settings by profile',
      (tester) async {
    bool openedSettings = false;
    String? moreRoute;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsSessionSidebar(
            userName: 'olani',
            onNewSession: () {},
            onOpenSettings: () => openedSettings = true,
            onMoreAction: (route) => moreRoute = route),
      ),
    ));
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('WORKSPACE'), findsNothing);
    expect(find.text('Agent sessions'), findsNothing);
    expect(find.text('Agent chat'), findsNothing);
    expect(find.text('Working changes'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Working changes')).dx,
      closeTo(tester.getTopLeft(find.text('Search')).dx, 1),
      reason: 'Workspace labels should align with New and Search labels.',
    );
    expect(find.text('Slicing rules'), findsNothing);
    expect(find.text('Settings'), findsNothing);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Working changes')).dy,
        greaterThan(tester.getTopLeft(find.text('Search')).dy));
    expect(find.textContaining('olani'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Settings'));
    expect(openedSettings, isTrue);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Agent sessions'), findsNothing);
    expect(find.text('Agent chat'), findsOneWidget);
    expect(find.text('Rebase Playground'), findsOneWidget);
    expect(find.text('Switch branch…'), findsOneWidget);
    expect(find.text('Open Repository…'), findsOneWidget);
    expect(find.text('Customize sidebar'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Agent chat')).dx,
      greaterThan(tester.getTopLeft(find.text('More')).dx),
      reason: 'More opens a floating menu to the right of its sidebar row.',
    );
    expect(
      tester.getTopLeft(find.text('Agent chat')).dy,
      closeTo(tester.getTopLeft(find.text('More')).dy, 12),
      reason: 'The menu aligns with More instead of opening below the list.',
    );
    await tester.tap(find.text('Customize sidebar'));
    await tester.pumpAndSettle();
    expect(moreRoute, 'customize-sidebar');
  });

  testWidgets('WindowsSessionSidebar can hide shortcuts without changing order',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsSessionSidebar(
          userName: 'olani',
          onNewSession: () {},
          onOpenSettings: () {},
          visibleShortcuts: const {'diffs', 'agents'},
        ),
      ),
    ));
    expect(find.text('Working changes'), findsOneWidget);
    expect(find.text('Connected editors'), findsOneWidget);
    expect(find.text('Commit stack'), findsNothing);
    expect(find.text('Checks'), findsNothing);
    expect(find.text('Review & publish'), findsNothing);
    expect(find.text('Sync & recovery'), findsNothing);
  });

  testWidgets('WindowsSessionSidebar groups and selects sessions',
      (tester) async {
    LauncherSessionItem? selected;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsSessionSidebar(
          userName: 'olani',
          sessions: const [
            LauncherSessionItem(
                id: 's1',
                title: 'DAG model',
                subtitle: 'otto · feat/dag-model',
                isRunning: true),
            LauncherSessionItem(
                id: 's2',
                title: 'Rebase onto main',
                subtitle: 'tally · main',
                group: 'Yesterday',
                timeLabel: '1d'),
          ],
          onSelectSession: (s) => selected = s,
          onNewSession: () {},
          onOpenSettings: () {},
        ),
      ),
    ));
    expect(find.text('Recent sessions'), findsOneWidget);
    await tester.tap(find.text('Recent sessions'));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    await tester.tap(find.text('DAG model'));
    expect(selected?.id, 's1');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Rebase');
    await tester.pump();
    final searchDialog = find.byType(WindowsSessionSearch);
    expect(
      find.descendant(of: searchDialog, matching: find.text('DAG model')),
      findsNothing,
    );
    expect(
      find.descendant(
          of: searchDialog, matching: find.text('Rebase onto main')),
      findsOneWidget,
    );
  });

  testWidgets('WindowsSessionLauncher selects repository and base branch',
      (tester) async {
    String? branch;
    String? opened;
    await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: !captureDesigns,
        theme: ThemeData(
            brightness: captureDesigns ? Brightness.dark : Brightness.light,
            splashFactory: NoSplash.splashFactory),
        home: Scaffold(
            body: WindowsSessionLauncher(
          selectedRepo: 'otto',
          selectedRepoPath: '/otto',
          selectedBranch: 'main',
          recentRepos: const ['/otto', '/tally'],
          branches: const ['main', 'feature/real'],
          onSelectRepo: (path) => opened = path,
          onSelectBranch: (b) => branch = b,
          onBrowseFolder: () {},
        ))));
    expect(find.text('Search repositories'), findsOneWidget);
    await captureDesign(tester, '02');
    await tester.tap(find.text('main').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('feature/real'));
    expect(branch, 'feature/real');
    await tester.ensureVisible(find.text('tally'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('tally'));
    await tester.pump();
    expect(opened, isNull);
    expect(find.text('main'), findsNothing);
    await tester.tap(find.widgetWithText(SurfaceAction, 'Open repository'));
    expect(opened, '/tally');
  });

  testWidgets(
      'repository search stays focused and stationary as results change',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsSessionLauncher(
          selectedRepo: 'empty',
          selectedRepoPath: '/projects/empty',
          selectedBranch: 'main',
          recentRepos: const [
            '/projects/alpha',
            '/projects/beta',
            '/projects/gamma',
            '/projects/delta',
          ],
          readyRepos: const [
            LauncherRepoStatus(
              name: 'empty',
              path: '/projects/empty',
              changeCount: 0,
              readiness: LauncherRepoReadiness.empty,
            ),
          ],
          branches: const ['main'],
          onSelectRepo: (_) {},
          onSelectBranch: (_) {},
          onBrowseFolder: () {},
        ),
      ),
    ));

    final search = find.byKey(const ValueKey('repository-search'));
    final editable =
        find.descendant(of: search, matching: find.byType(EditableText));
    expect(find.text('alpha'), findsOneWidget);
    await tester.tap(search);
    final initialPosition = tester.getTopLeft(search);
    await tester.enterText(search, 'Z');
    await tester.pumpAndSettle();
    expect(find.text('No matching repositories'), findsOneWidget);
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    expect(tester.getTopLeft(search), initialPosition);

    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: 'ZZ',
      selection: const TextSelection.collapsed(offset: 2),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editable).controller.text, 'ZZ');
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    expect(tester.getTopLeft(search), initialPosition);

    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: 'Z',
      selection: const TextSelection.collapsed(offset: 1),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(tester.widget<EditableText>(editable).controller.text, isEmpty);
    expect(tester.getTopLeft(search), initialPosition);
  });

  testWidgets(
      'WindowsSessionLauncher renders Ready to slice rows and Slice action',
      (tester) async {
    LauncherRepoStatus? sliced;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
            body: WindowsSessionLauncher(
          selectedRepo: 'otto_ui',
          selectedRepoPath: '/otto',
          readyRepos: const [
            LauncherRepoStatus(
                name: 'otto_ui',
                path: '/otto',
                changeCount: 4,
                additions: 52,
                deletions: 9),
            LauncherRepoStatus(name: 'tally', path: '/tally'),
          ],
          onSelectRepo: (_) {},
          onSelectBranch: (_) {},
          onSliceRepo: (r) => sliced = r,
          onBrowseFolder: () {},
        ))));
    expect(find.text('4 changes · +52 −9'), findsOneWidget);
    expect(find.text('Recent repository · status not checked'), findsOneWidget);
    await tester.ensureVisible(find.text('Review working changes'));
    await tester.tap(find.text('Review working changes'));
    expect(sliced?.name, 'otto_ui');
    expect(find.byType(LauncherComposer), findsOneWidget);
  });

  testWidgets('repository access and readiness states have explicit recovery',
      (tester) async {
    final retried = <String>[];
    var choseFolder = false;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsSessionLauncher(
          selectedRepo: 'denied',
          selectedRepoPath: '/denied',
          branches: const [],
          readyRepos: const [
            LauncherRepoStatus(
              name: 'denied',
              path: '/denied',
              readiness: LauncherRepoReadiness.accessDenied,
              message: 'Folder permissions need attention.',
            ),
            LauncherRepoStatus(
              name: 'dirty',
              path: '/dirty',
              changeCount: 3,
              additions: 8,
              deletions: 2,
              readiness: LauncherRepoReadiness.dirty,
            ),
            LauncherRepoStatus(
              name: 'missing-branch',
              path: '/missing-branch',
              readiness: LauncherRepoReadiness.missingBranch,
            ),
            LauncherRepoStatus(
              name: 'empty',
              path: '/empty',
              readiness: LauncherRepoReadiness.empty,
            ),
          ],
          onSelectRepo: (_) {},
          onSelectBranch: (_) {},
          onSliceRepo: (_) {},
          onBrowseFolder: () => choseFolder = true,
          onRetryRepositoryStatus: (repo) => retried.add(repo.path),
        ),
      ),
    ));

    expect(find.text('Repository access denied'), findsOneWidget);
    expect(find.text('Folder permissions need attention.'), findsOneWidget);
    expect(
      tester
          .widget<SurfaceAction>(
            find.widgetWithText(SurfaceAction, 'Open repository'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Retry checks'));
    expect(retried, ['/denied']);
    await tester.ensureVisible(find.text('Choose another folder'));
    await tester.tap(find.text('Choose another folder'));
    expect(choseFolder, isTrue);

    await tester.ensureVisible(find.text('dirty'));
    await tester.tap(find.text('dirty'));
    await tester.pumpAndSettle();
    expect(find.text('Working tree has changes'), findsOneWidget);
    expect(find.textContaining('3 changes are present'), findsOneWidget);

    await tester.ensureVisible(find.text('missing-branch'));
    await tester.tap(find.text('missing-branch'));
    await tester.pumpAndSettle();
    expect(find.text('Branch unavailable'), findsNWidgets(2));
    expect(find.text('Choose another folder'), findsOneWidget);

    await tester.ensureVisible(find.text('empty'));
    await tester.tap(find.text('empty'));
    await tester.pumpAndSettle();
    expect(find.text('Empty repository'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recovery repository state remains scrollable in compact window',
      (tester) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsSessionLauncher(
          selectedRepo: 'blocked',
          selectedRepoPath: '/blocked',
          readyRepos: const [
            LauncherRepoStatus(
              name: 'blocked',
              path: '/blocked',
              readiness: LauncherRepoReadiness.accessDenied,
            ),
          ],
          onSelectRepo: (_) {},
          onSelectBranch: (_) {},
          onBrowseFolder: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Repository access denied'), findsOneWidget);
    expect(find.text('Choose another folder'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('LauncherComposer submits prompt and toggles Auto',
      (tester) async {
    String? prompt;
    bool autoToggled = false;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
            body: LauncherComposer(
          activeModelName: 'Claude 3.5 Sonnet',
          availableModels: const [],
          isAutoEnabled: true,
          onBrowseFolder: () {},
          onSubmitPrompt: (p) => prompt = p,
          onToggleAuto: () => autoToggled = true,
        ))));
    await tester.enterText(find.byType(TextField), 'slice auth changes');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(prompt, 'slice auth changes');
    await tester.tap(find.text('Auto'));
    expect(autoToggled, isTrue);
  });

  testWidgets(
      'WindowsShellScreen Session Launcher mode renders and opens workspace in unified layout',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(createTestApp(
        child: const WindowsShellScreen(initialSessionLauncher: true)));
    await tester.pumpAndSettle();
    expect(find.byType(WindowsSessionSidebar), findsOneWidget);
    expect(find.byType(WindowsSessionLauncher), findsOneWidget);
    // The page title is suppressed while the expanded sidebar already marks
    // the New destination.
    expect(find.text('New stack session'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Rebase Playground'), findsOneWidget);
    await tester.tapAt(const Offset(1300, 850));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Studio Workspace'));
    await tester.pumpAndSettle();
    expect(find.byType(WindowsSessionSidebar), findsOneWidget);
    expect(find.byType(WindowsSessionLauncher), findsNothing);
    expect(find.text('Stack'), findsNWidgets(2));
    expect(find.text('Commit stack'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
