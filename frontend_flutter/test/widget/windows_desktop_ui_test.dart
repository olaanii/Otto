import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/ide_agent_profile.dart';
import 'package:otto_frontend/domain/models/llm_provider_config.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_command_bar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_content_dialog.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_fluent_theme.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_navigation_view.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_launcher.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_session_sidebar.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_title_bar.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

// --- Test Fakes & Helpers ---

class FakeWorkspaceNotifier extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  @override
  String get activeRepositoryPath => state.repositoryPath;

  FakeWorkspaceNotifier([WorkspaceState? state])
      : super(
          state ??
              WorkspaceState(
                activeAgents: [
                  IdeAgentProfile(
                    id: 'antigravity',
                    name: 'Google Antigravity',
                    description: 'Agent-first IDE & autonomous commit daemon',
                    colorHex: '#4285F4',
                    iconKey: 'antigravity',
                    isActive: true,
                    lastActiveAt: DateTime.now(),
                  ),
                  IdeAgentProfile(
                    id: 'cursor',
                    name: 'Cursor',
                    description: 'AI code editor',
                    colorHex: '#00D8A5',
                    iconKey: 'cursor',
                    isActive: true,
                    lastActiveAt: DateTime.now(),
                  ),
                  IdeAgentProfile(
                    id: 'vscode',
                    name: 'VS Code',
                    description: 'Visual Studio Code & Copilot',
                    colorHex: '#007ACC',
                    iconKey: 'vscode',
                    isActive: false,
                    lastActiveAt: DateTime.now(),
                  ),
                ],
                stackGraph: StackDependencyGraph(
                  commits: [
                    AtomicCommitUnit(
                      id: 'c1',
                      type: 'feat',
                      scope: 'stack',
                      summary: 'feat/stack-model',
                      branchName: 'feat/stack-model',
                      prNumber: 241,
                      status: CommitStatus.readyToPush,
                      isPushed: true,
                      additions: 30,
                      deletions: 5,
                    ),
                    AtomicCommitUnit(
                      id: 'c2',
                      type: 'feat',
                      scope: 'diff',
                      summary: 'feat/diff-parser',
                      branchName: 'feat/diff-parser',
                      prNumber: 242,
                      status: CommitStatus.draft,
                      parentCommitId: 'c1',
                      additions: 45,
                      deletions: 10,
                    ),
                    AtomicCommitUnit(
                      id: 'c3',
                      type: 'feat',
                      scope: 'dag',
                      summary: 'feat/dag-view',
                      branchName: 'feat/dag-view',
                      prNumber: 243,
                      status: CommitStatus.inReview,
                      parentCommitId: 'c2',
                      additions: 20,
                      deletions: 2,
                    ),
                    AtomicCommitUnit(
                      id: 'c4',
                      type: 'fix',
                      scope: 'rebase',
                      summary: 'fix/rebase-conflict',
                      branchName: 'fix/rebase-conflict',
                      prNumber: 244,
                      status: CommitStatus.readyToPush,
                      parentCommitId: 'c3',
                      additions: 15,
                      deletions: 3,
                    ),
                  ],
                ),
              ),
        );

  @override
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async {}

  @override
  void selectCommit(String? commitId) {
    state = state.copyWith(selectedCommitId: commitId);
  }

  @override
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async {
    state = state.copyWith(guardrailPolicy: policy);
  }

  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) async {
    return null;
  }

  @override
  Future<bool> pushStack() async {
    return true;
  }
}

class FakeAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  FakeAuthNotifier([AuthState? state])
      : super(
          state ??
              AuthState(
                status: AuthStatus.authenticated,
                session: ClerkUserSession(
                  userId: 'user_otto_win11',
                  email: 'win11@otto.dev',
                  fullName: 'Windows Developer',
                  sessionToken: 'session_token_win11',
                  jwt: 'jwt_token_win11',
                  expiresAt: DateTime.now().add(const Duration(days: 14)),
                  isGithubConnected: true,
                  githubUsername: 'otto-windows-dev',
                ),
              ),
        );

  @override
  Future<void> checkActiveSession({bool silent = false}) async {}

  @override
  Future<void> checkInteractiveSession(
      {required bool Function() shouldApply}) async {}

  @override
  void setSignInProvider(String? provider) {}

  @override
  Future<bool> signInWithTicket(String ticket) async => true;

  @override
  Future<void> signOut() async {
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}

class FakeLlmSelectorNotifier extends StateNotifier<LlmSelectorState>
    implements LlmSelectorNotifier {
  FakeLlmSelectorNotifier([LlmSelectorState? state])
      : super(state ??
            LlmSelectorState(providers: LlmProviderConfig.standardProviders));

  @override
  Future<void> loadProviders() async {}

  @override
  void selectProvider(LlmProviderConfig provider) {
    state = state.copyWith(selectedProvider: provider);
  }

  @override
  Future<List<AtomicCommitUnit>> refineUncommittedDiffs({
    String? instructions,
    String? baseBranch,
  }) async =>
      [];

  @override
  Future<({String description, String? scope, String summary, String type})>
      generateConventionalCommit(List<DiffHunk> hunks) async {
    return (
      type: 'feat',
      scope: 'windows-ui',
      summary: 'implement Windows 11 Fluent desktop suite',
      description:
          'Comprehensive widget tests verifying Fluent Mica desktop UI',
    );
  }
}

List<Override> createTestOverrides({
  WorkspaceState? workspaceState,
  AuthState? authState,
  LlmSelectorState? llmState,
}) {
  return [
    workspaceProvider
        .overrideWith((ref) => FakeWorkspaceNotifier(workspaceState)),
    authStateProvider.overrideWith((ref) => FakeAuthNotifier(authState)),
    llmSelectorProvider
        .overrideWith((ref) => FakeLlmSelectorNotifier(llmState)),
  ];
}

Widget createTestApp({
  required Widget child,
  List<Override>? overrides,
}) {
  return ProviderScope(
    overrides: overrides ?? createTestOverrides(),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true)
          .copyWith(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: child,
      ),
    ),
  );
}

void main() {
  testWidgets('Windows shortcuts, Unicode and palette selection with semantics',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
    await tester.pumpAndSettle();

    Future<void> press(LogicalKeyboardKey key,
        {bool ctrl = false, bool shift = false}) async {
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    for (final key in [LogicalKeyboardKey.keyK, LogicalKeyboardKey.f3]) {
      await press(key, ctrl: key == LogicalKeyboardKey.keyK);
      expect(find.text('Search sessions and messages'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
    }
    await press(LogicalKeyboardKey.f3, ctrl: true);
    expect(find.text('Search sessions and messages'), findsNothing);
    await press(LogicalKeyboardKey.f1, shift: true);
    expect(find.text('Search commands'), findsNothing);
    await press(LogicalKeyboardKey.keyP, ctrl: true, shift: true);
    final field = find.widgetWithText(TextField, 'Search commands');
    final editable =
        find.descendant(of: field, matching: find.byType(EditableText));
    final input = tester.widget<EditableText>(editable);
    expect(input.focusNode.hasFocus, isTrue);
    for (var i = 0; i < 12; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Settings'))
            .selected,
        isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    const query = 'café 東京 مرحبا 👩🏾‍💻 e\u0301';
    tester.testTextInput.enterText(query);
    await tester.pumpAndSettle();
    expect(input.controller.text, query);
    expect(tester.getSemantics(editable).value, query);
    expect(find.text('No matching commands'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(input.focusNode.hasFocus, isTrue);
    await press(LogicalKeyboardKey.keyA, ctrl: true);
    expect(input.controller.selection.textInside(query), query);
    tester.testTextInput.enterText('search sessions');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Search sessions'))
            .selected,
        isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Search sessions and messages'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    await press(LogicalKeyboardKey.f1);
    expect(field, findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    await press(LogicalKeyboardKey.keyN, ctrl: true);
    expect(find.byType(WindowsSessionLauncher), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('1. WindowsShellScreen Desktop Screen Size Rendering', () {
    testWidgets(
        'minimum window keeps project context and one recent per folder',
        (tester) async {
      tester.view.physicalSize = const Size(960, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final project = WorkspaceState(
        repositoryPath: 'projects/alpha',
        repositoryName: 'alpha',
        verifiedBranch: 'feature/long-branch-name-for-the-active-project',
        recentWorkspaces: const ['projects/alpha/', 'projects/./alpha'],
      );
      await tester.pumpWidget(createTestApp(
        overrides: createTestOverrides(workspaceState: project),
        child: const WindowsShellScreen(),
      ));
      await tester.pumpAndSettle();
      // The expanded sidebar owns navigation/context; the title bar no longer
      // repeats the active branch beside it.
      expect(find.text(project.verifiedBranch), findsNothing);
      expect(find.text('Commit stack'), findsOneWidget);
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      // Repository identity appears once in the workspace bar; equivalent
      // recent folder paths stay deduped in the repository picker.
      expect(find.text('alpha'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly at 1280x800 resolution with zero exceptions',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      // Verify core unified Claude Desktop + Windows 11 components
      expect(find.byType(WindowsShellScreen), findsOneWidget);
      expect(find.byType(WindowsTitleBar), findsOneWidget);
      expect(find.byType(WindowsSessionSidebar), findsOneWidget);

      // Verify Figma Slice Workspace items
      // The sidebar owns navigation; Stack appears in the heading and view
      // switcher without a second row of journey tabs.
      expect(find.text('Stack'), findsNWidgets(2));
      expect(find.byType(SegmentedButton<bool>), findsOneWidget);
      expect(find.text('DAG'), findsOneWidget);
      expect(find.text('Commit stack'), findsOneWidget);
      expect(find.text('Working changes'), findsOneWidget);
      expect(find.text('Checks'), findsOneWidget);

      // Assert zero exceptions / overflows occurred
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'renders cleanly at 1920x1080 Full HD resolution with zero exceptions',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(WindowsShellScreen), findsOneWidget);
      expect(find.byType(WindowsTitleBar), findsOneWidget);
      expect(find.byType(WindowsSessionSidebar), findsOneWidget);

      // Verify default Tab 0 Figma Stacked PR branches
      expect(find.textContaining('feat/stack-model'), findsWidgets);
      expect(find.textContaining('feat/diff-parser'), findsWidgets);
      expect(find.textContaining('feat/dag-view'), findsWidgets);
      expect(find.textContaining('fix/rebase-conflict'), findsWidgets);

      expect(tester.takeException(), isNull);
    });
  });

  group('2. WindowsShellScreen Tab and Subview Switching', () {
    testWidgets(
        'switches between Stacked PRs and Working changes subviews in Tab 0',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      // Initial subview: Slice Workspace
      expect(find.textContaining('feat/stack-model'), findsWidgets);
      expect(find.textContaining('#241'), findsOneWidget);

      // The sidebar is the primary navigation for workspace destinations.
      await tester.tap(find.text('Working changes').last);
      await tester.pumpAndSettle();

      // Verify Working changes content rendered (Clean empty state)
      expect(find.text('Working tree clean'), findsOneWidget);

      // Switch back to Stacked PRs via Back button
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens Working changes from the sidebar', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Working changes').last);
      await tester.pumpAndSettle();

      expect(find.text('Working tree clean'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('workspace shortcuts do not add unnamed button semantics',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      final unnamedSelectedButton = find.byWidgetPredicate((widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          widget.properties.selected != null &&
          (widget.properties.label == null ||
              widget.properties.label!.trim().isEmpty));
      expect(unnamedSelectedButton, findsNothing);
      for (final label in const [
        'Working changes',
        'Commit stack',
        'Connected editors',
      ]) {
        expect(
          find.byWidgetPredicate((widget) =>
              widget is Semantics &&
              widget.properties.button == true &&
              widget.properties.selected != null &&
              widget.properties.label == label),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('switches to Rebase Playground (Tab 2) via More menu',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Working Changes & Diffs'), findsNothing);
      expect(find.text('AI Agents'), findsNothing);
      await tester.tap(find.text('Rebase Playground'));
      await tester.pumpAndSettle();

      expect(find.text('Rebase canvas'), findsNWidgets(2));
      expect(find.textContaining('commits in stack'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens Connected editors from the sidebar', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createTestApp(child: const WindowsShellScreen()));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ListView).last, const Offset(0, -240));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connected editors').last);
      await tester.pumpAndSettle();

      expect(find.text('2 editors connected'), findsOneWidget);
      expect(find.text('Google Antigravity'), findsWidgets);
      expect(find.text('Cursor'), findsWidgets);
      expect(find.text('Visual Studio Code'), findsWidgets);
      expect(find.text('Claude Code'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('3. Windows TitleBar, CommandBar, and NavigationView Component Tests',
      () {
    testWidgets(
        'WindowsTitleBar renders session title, controls, and caption buttons cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: const WindowsTitleBar(
              sessionTitle: 'implement frontend_flutter logic',
            ),
            body: Container(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('implement frontend_flutter logic'), findsOneWidget);
      expect(find.byTooltip('Menu'), findsOneWidget);
      expect(find.byTooltip('Toggle Sidebar'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byTooltip('Forward'), findsOneWidget);
      expect(find.byTooltip('Command Palette'), findsOneWidget);

      // Verify caption control tooltips and right-edge alignment
      expect(find.byTooltip('Minimize'), findsOneWidget);
      expect(find.byTooltip('Maximize'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      final closeRight = tester.getTopRight(find.byTooltip('Close')).dx;
      expect(closeRight, greaterThan(1260));

      expect(tester.takeException(), isNull);
    });

    testWidgets('WindowsTitleBar can omit a title already shown in the sidebar',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: const WindowsTitleBar(
              sessionTitle: 'Connected editors',
              showSessionTitle: false,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected editors'), findsNothing);
      expect(find.byTooltip('Toggle Sidebar'), findsOneWidget);
      expect(find.byTooltip('Command Palette'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'WindowsTitleBar triggers command palette from terminal icon cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      bool commandSearched = false;

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: WindowsTitleBar(
              onCommandSearch: () => commandSearched = true,
            ),
            body: Container(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New stack session'), findsOneWidget);

      await tester.tap(find.byTooltip('Command Palette'));
      await tester.pumpAndSettle();
      expect(commandSearched, isTrue);

      expect(tester.takeException(), isNull);
    });

    testWidgets('WindowsTitleBar exposes named navigation controls',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();

      var sidebarToggled = false;
      var selectedMode = false;

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: WindowsTitleBar(
              onToggleSidebar: () => sidebarToggled = true,
              onModeChanged: (isLauncher) => selectedMode = isLauncher,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Menu'), findsOneWidget);
      expect(find.bySemanticsLabel('Toggle Sidebar'), findsOneWidget);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      expect(find.bySemanticsLabel('Forward'), findsOneWidget);
      expect(find.bySemanticsLabel('Studio Workspace'), findsOneWidget);
      expect(find.bySemanticsLabel('Session Launcher'), findsOneWidget);
      expect(find.bySemanticsLabel('Command Palette'), findsOneWidget);

      await tester.tap(find.byTooltip('Toggle Sidebar'));
      await tester.pump();
      expect(sidebarToggled, isTrue);

      await tester.tap(find.byTooltip('Session Launcher'));
      await tester.pump();
      expect(selectedMode, isTrue);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('WindowsTitleBar sidebar control supports Tab and Space',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var sidebarToggled = false;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            appBar: WindowsTitleBar(
              onToggleSidebar: () => sidebarToggled = true,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(sidebarToggled, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'WindowsCommandBar renders branch pill, buttons, switch, and user profile cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      bool autoPilotToggled = false;
      bool syncClicked = false;
      bool refineClicked = false;

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: WindowsCommandBar(
              currentBranch: 'feat/fluent-test',
              pendingCommitCount: 5,
              isAutoPilot: false,
              userSession: ClerkUserSession(
                userId: 'user_test',
                email: 'test@otto.dev',
                fullName: 'Alice Dev',
                sessionToken: 'token_123',
                jwt: 'jwt_123',
                expiresAt: DateTime.now().add(const Duration(days: 7)),
              ),
              onAutoPilotChanged: (val) => autoPilotToggled = val,
              onSyncNow: () => syncClicked = true,
              onRefineWithAi: () => refineClicked = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Check branch pill
      expect(find.text('feat/fluent-test'), findsOneWidget);

      // Check Sync now with badge count
      expect(find.text('Sync now'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);

      // Check Refine with AI button
      expect(find.text('Refine with AI'), findsOneWidget);

      // Check Auto-Pilot switch and toggle interaction
      expect(find.text('Auto-Pilot'), findsOneWidget);
      final switchFinder = find.byType(FluentToggleSwitch);
      expect(switchFinder, findsOneWidget);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(autoPilotToggled, isTrue);

      // Check Sync now tap
      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();
      expect(syncClicked, isTrue);

      // Check Refine with AI tap
      await tester.tap(find.text('Refine with AI'));
      await tester.pumpAndSettle();
      expect(refineClicked, isTrue);

      // Check User pill
      expect(find.text('Alice Dev'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('WindowsCommandBar stops sync animation for reduced motion',
        (tester) async {
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester
          .binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WindowsCommandBar(
              currentBranch: 'main',
              isSyncing: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));

      final syncIcon = find.byIcon(Icons.sync_rounded);
      final rotation = tester.widget<Transform>(
        find.ancestor(of: syncIcon, matching: find.byType(Transform)).first,
      );
      expect(rotation.transform.storage[0], closeTo(1, 0.0001));
      expect(rotation.transform.storage[1], closeTo(0, 0.0001));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'WindowsNavigationView renders expanded and collapsed states without RenderFlex overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int selectedIndex = 0;

      final navItems = [
        const FluentNavigationItem(
          label: 'Stacked PRs',
          icon: Icons.account_tree_outlined,
          badgeCount: 4,
        ),
        const FluentNavigationItem(
          label: 'Diff Viewer',
          icon: Icons.difference_outlined,
          badgeCount: 9,
        ),
        const FluentNavigationItem(
          label: 'Rebase Playground',
          icon: Icons.tune_rounded,
        ),
        const FluentNavigationItem(
          label: 'AI Agents',
          icon: Icons.smart_toy_outlined,
          badgeCount: 2,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Row(
              children: [
                WindowsNavigationView(
                  selectedIndex: selectedIndex,
                  onIndexChanged: (idx) => selectedIndex = idx,
                  items: navItems,
                  activeAgents: [
                    IdeAgentProfile(
                      id: 'antigravity',
                      name: 'Google Antigravity',
                      description: 'Autonomous Coding & Slicing Agent',
                      colorHex: '#4285F4',
                      iconKey: 'bot',
                      isActive: true,
                      lastActiveAt: DateTime.now(),
                    ),
                  ],
                ),
                const Expanded(child: SizedBox()),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expanded pane checks
      expect(find.text('Workspace'), findsOneWidget);
      expect(find.text('Active IDE Agents'), findsOneWidget);
      expect(find.text('Settings & Policy'), findsOneWidget);
      expect(find.text('Stacked PRs'), findsOneWidget);

      // Collapse navigation pane via menu button
      final menuButton = find.byTooltip('Collapse Navigation Pane');
      expect(menuButton, findsOneWidget);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();

      // After collapse, text labels are hidden
      expect(find.text('Workspace'), findsNothing);
      expect(find.text('Active IDE Agents'), findsNothing);

      // Re-expand navigation pane
      final expandButton = find.byTooltip('Expand Navigation Pane');
      expect(expandButton, findsOneWidget);
      await tester.tap(expandButton);
      await tester.pumpAndSettle();

      // Labels re-appear
      expect(find.text('Workspace'), findsOneWidget);
      expect(find.text('Active IDE Agents'), findsOneWidget);

      // Verify zero RenderFlex overflows throughout collapse/expand
      expect(tester.takeException(), isNull);
    });
  });

  group('4. Windows11KeyboardShortcutsDialog Tests', () {
    testWidgets('renders all keyboard shortcut sections, labels, and keycaps',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Windows11KeyboardShortcutsDialog(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Title & Subtitle
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      expect(
          find.text('Otto · Ctrl-based shortcuts on Windows'), findsOneWidget);

      // Section titles
      expect(find.text('WORKSPACE'), findsOneWidget);
      expect(find.text('GLOBAL'), findsOneWidget);
      expect(find.text('COMMIT'), findsOneWidget);
      expect(find.text('REBASE CANVAS'), findsOneWidget);

      // Workspace shortcuts
      expect(find.text('Open HUD'), findsOneWidget);
      expect(find.text('Stacked PRs'), findsOneWidget);
      expect(find.text('Diff Viewer'), findsOneWidget);
      expect(find.text('Rebase Canvas'), findsOneWidget);
      expect(find.text('AI Agents'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      // Global shortcuts
      expect(find.text('Sync now'), findsOneWidget);
      expect(find.text('Toggle Auto-Pilot'), findsOneWidget);

      // Commit shortcuts
      expect(find.text('Generate message'), findsOneWidget);
      expect(find.text('Stage hunk'), findsOneWidget);
      expect(find.text('Unstage hunk'), findsOneWidget);
      expect(find.text('Commit'), findsOneWidget);

      // Rebase canvas shortcuts
      expect(find.text('Move commit up'), findsOneWidget);
      expect(find.text('Move commit down'), findsOneWidget);
      expect(find.text('Apply rebase'), findsNothing);

      // Keycaps
      expect(find.text('Ctrl'), findsWidgets);
      expect(find.text('Shift'), findsWidgets);
      expect(find.text('K'), findsWidgets);
      expect(find.text('1'), findsWidgets);
      expect(find.text('2'), findsWidgets);
      expect(find.text('3'), findsWidgets);
      expect(find.text('4'), findsWidgets);
      expect(find.text('Alt'), findsWidgets);
      expect(find.text('Enter'), findsWidgets);

      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'dismisses cleanly when close button is tapped via show() method',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: ElevatedButton(
                  onPressed: () =>
                      Windows11KeyboardShortcutsDialog.show(context),
                  child: const Text('Open Shortcuts Dialog'),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open dialog
      await tester.tap(find.text('Open Shortcuts Dialog'));
      await tester.pumpAndSettle();

      expect(find.byType(Windows11KeyboardShortcutsDialog), findsOneWidget);

      // Tap close button (Icons.close)
      final closeButton = find.widgetWithIcon(IconButton, Icons.close);
      expect(closeButton, findsOneWidget);
      await tester.tap(closeButton);
      await tester.pumpAndSettle();

      // Dialog is dismissed
      expect(find.byType(Windows11KeyboardShortcutsDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
