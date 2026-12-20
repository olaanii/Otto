import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/constants/api_endpoints.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/network/sse_client.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/ide_agent_profile.dart';
import 'package:otto_frontend/domain/models/llm_provider_config.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/domain/repositories/i_git_repository.dart';
import 'package:otto_frontend/domain/usecases/rebase_and_reorder_stack_usecase.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_agent_chat_workspace.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_plan_journey.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_agent_connector.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/rebase_canvas_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';
import 'package:otto_frontend/presentation/screens/settings_dialog.dart';
import 'package:otto_frontend/presentation/widgets/settings/antigravity_identity_tab.dart';

class _InMemorySecureStorage implements SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<void> clearAll() async => _store.clear();

  @override
  Future<void> clearSession() async {
    _store.remove(SecureStorageService.keyClerkToken);
    _store.remove(SecureStorageService.keyClerkJwt);
    _store.remove(SecureStorageService.keyUserId);
  }

  @override
  Future<void> delete(String key) async => _store.remove(key);

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;
}

class _FakeGitRepository implements IGitRepository {
  final List<List<String>> recordedRebaseOrders = [];
  final List<String> recordedBranchSwitches = [];
  StackDependencyGraph currentGraph;

  _FakeGitRepository(this.currentGraph);

  @override
  Future<
      ({
        List<FileDiff> uncommittedDiffs,
        StackDependencyGraph stackGraph,
        String currentBranch
      })> fetchWorkspaceState() async {
    return (
      uncommittedDiffs: const <FileDiff>[],
      stackGraph: currentGraph,
      currentBranch: 'main',
    );
  }

  @override
  Future<String> getRawDiff() async => '';

  @override
  Future<void> switchWorkspaceBranch(String branch) async {
    recordedBranchSwitches.add(branch);
  }

  @override
  Future<AtomicCommitUnit> createAtomicCommit({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<AtomicCommitUnit>> splitCommit({
    required String commitId,
    required List<List<DiffHunk>> partitionedHunks,
    required String newSliceTitle,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<Map<String, dynamic>> previewRebase(List<String> orderedCommitIds,
          {String? baseBranch}) async =>
      {
        'ok': true,
        'confirmation_token': 'test-token',
        'confirmation_expires_at':
            DateTime.now().add(const Duration(minutes: 1)).toIso8601String(),
      };

  @override
  Future<StackDependencyGraph> rebaseAndReorderStack(
      List<String> orderedCommitIds,
      {required String confirmationToken,
      String? baseBranch}) async {
    recordedRebaseOrders.add(List<String>.from(orderedCommitIds));
    final byId = {for (final c in currentGraph.commits) c.id: c};
    currentGraph = StackDependencyGraph(
      commits: [
        for (final id in orderedCommitIds)
          if (byId.containsKey(id)) byId[id]!,
      ],
    );
    return currentGraph;
  }

  @override
  Future<void> pushAtomicStack({
    required List<String> commitIds,
    bool openDraftPrs = true,
  }) async {}

  @override
  Stream<SseEvent> watchGitEvents() => const Stream.empty();
}

class _FakeWorkspaceNotifier extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  _FakeWorkspaceNotifier(super.state);

  @override
  String get activeRepositoryPath => state.repositoryPath;

  void openProject(String path) {
    final parts = path
        .split(RegExp(r'[\\/]'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    state = state.copyWith(
      repositoryPath: path,
      repositoryName: parts.isEmpty ? path : parts.last,
      currentBranch: 'main',
      verifiedBranch: 'main',
      localBranches: const ['main'],
      clearSelectedCommitId: true,
    );
  }

  @override
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async {}

  @override
  void selectCommit(String? commitId) =>
      state = state.copyWith(selectedCommitId: commitId);

  @override
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async =>
      state = state.copyWith(guardrailPolicy: policy);

  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) async =>
      null;

  @override
  Future<bool> pushStack() async => true;
}

class _FakeAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  _FakeAuthNotifier([AuthState? initial])
      : super(initial ?? const AuthState(status: AuthStatus.unauthenticated));

  @override
  void setSignInProvider(String? provider) {
    final normalized = provider?.trim().toLowerCase();
    state = state.copyWith(
      signInProvider:
          normalized == 'github' || normalized == 'google' ? normalized : null,
      clearSignInProvider: normalized != 'github' && normalized != 'google',
    );
  }

  @override
  Future<void> checkActiveSession({bool silent = false}) async {}

  @override
  Future<void> checkInteractiveSession(
      {required bool Function() shouldApply}) async {}

  @override
  Future<bool> signInWithTicket(String ticket) async => true;

  @override
  Future<void> signOut() async =>
      state = const AuthState(status: AuthStatus.unauthenticated);
}

class _FakeLlmSelectorNotifier extends StateNotifier<LlmSelectorState>
    implements LlmSelectorNotifier {
  _FakeLlmSelectorNotifier()
      : super(LlmSelectorState(providers: LlmProviderConfig.standardProviders));

  @override
  Future<void> loadProviders() async {}

  @override
  void selectProvider(LlmProviderConfig provider) =>
      state = state.copyWith(selectedProvider: provider);

  @override
  Future<List<AtomicCommitUnit>> refineUncommittedDiffs(
          {String? instructions, String? baseBranch}) async =>
      [];

  @override
  Future<({String description, String? scope, String summary, String type})>
      generateConventionalCommit(List<DiffHunk> hunks) async {
    return (
      type: 'feat',
      scope: 'test',
      summary: 'test commit',
      description: 'test description',
    );
  }
}

ApiClient _buildMockApiClient({
  required Map<String, dynamic> llmProvidersResponse,
  Map<String, dynamic>? syncStatusResponse,
}) {
  final storage = _InMemorySecureStorage();
  final dio = Dio(BaseOptions(baseUrl: ApiEndpoints.baseUrl));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.path == ApiEndpoints.providers) {
          return handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: llmProvidersResponse,
            ),
          );
        }
        if (options.path == ApiEndpoints.antigravityStatus) {
          return handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: {'ok': true, 'connected': false, 'user': null},
            ),
          );
        }
        if (options.path == ApiEndpoints.githubUser) {
          return handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: {'ok': false, 'user': null},
            ),
          );
        }
        if (options.path == ApiEndpoints.syncStatus) {
          return handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 200,
              data: syncStatusResponse ??
                  {
                    'connected': false,
                    'owner': '',
                    'repo': '',
                    'lastSyncedAt': ''
                  },
            ),
          );
        }
        return handler.resolve(
          Response<Map<String, dynamic>>(
            requestOptions: options,
            statusCode: 200,
            data: {'ok': true},
          ),
        );
      },
    ),
  );
  return ApiClient(secureStorage: storage, customDio: dio);
}

void main() {
  testWidgets('local editor confirmation stays in Otto and cancels cleanly',
      (tester) async {
    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: ApiEndpoints.baseUrl));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options);
      handler.resolve(Response<Map<String, dynamic>>(
        requestOptions: options,
        statusCode: 200,
        data: {
          'ok': true,
          'agentId': 'vscode',
          if (options.path == ApiEndpoints.agentsConnect) 'token': 'test-only',
          if (options.path == ApiEndpoints.agentsConfirm) 'connected': true,
        },
      ));
    }));
    final client =
        ApiClient(secureStorage: _InMemorySecureStorage(), customDio: dio);
    String? status;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(client),
        workspaceProvider
            .overrideWith((ref) => _FakeWorkspaceNotifier(WorkspaceState())),
      ],
      child: MaterialApp(
          home: Scaffold(
              body: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => WindowsAgentConnector.connect(
            context: context,
            ref: ref,
            agent: const IdeAgentProfile(
                id: 'vscode',
                name: 'VS Code',
                description: '',
                colorHex: '',
                iconKey: ''),
            repoPath: 'projects/東京',
            showInfoBar: ({required message, isError = false}) =>
                status = message,
          ),
          child: const Text('Pair'),
        ),
      ))),
    ));
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(find.textContaining('projects/東京'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(requests.map((r) => r.path),
        [ApiEndpoints.agentsConnect, ApiEndpoints.agentsConfirm]);
    expect(requests.first.data['workspacePath'], 'projects/東京');
    expect(requests.last.data,
        {'agentId': 'vscode', 'token': 'test-only', 'openEditor': true});
    expect(status, 'VS Code connected');
  });

  group('URL & Pull Request Helpers', () {
    test('isSafeExternalHttpUrl permits only http and https schemes', () {
      expect(
          isSafeExternalHttpUrl('https://github.com/org/repo/pull/12'), isTrue);
      expect(isSafeExternalHttpUrl('http://localhost:3000/agents/authorize'),
          isTrue);
      expect(isSafeExternalHttpUrl('javascript:alert(1)'), isFalse);
      expect(isSafeExternalHttpUrl('file:///C:/Windows/System32/calc.exe'),
          isFalse);
      expect(isSafeExternalHttpUrl('cmd://foo'), isFalse);
      expect(isSafeExternalHttpUrl(''), isFalse);
    });

    test(
        'resolvePullRequestUrl constructs real PR or repo URL without /pulls fallback',
        () {
      expect(
        resolvePullRequestUrl(
          prUrl: 'https://github.com/acme/otto/pull/99',
          prNumber: 12,
          owner: 'other',
          repo: 'repo',
        ),
        'https://github.com/acme/otto/pull/99',
      );
      expect(
        resolvePullRequestUrl(prNumber: 42, owner: 'acme', repo: 'otto'),
        'https://github.com/acme/otto/pull/42',
      );
      expect(
        resolvePullRequestUrl(prNumber: null, owner: 'acme', repo: 'otto'),
        'https://github.com/acme/otto',
      );
      expect(
        resolvePullRequestUrl(prNumber: 42, owner: null, repo: null),
        'https://github.com',
      );
    });

    test('sync metadata clears a previous repository when no remote exists',
        () {
      final previous = parseGitHubSyncMetadata({
        'owner': 'acme',
        'repo': 'portfolio',
        'lastSyncedAt': '2026-12-12T12:00:00Z',
      });
      final current = parseGitHubSyncMetadata({
        'owner': '',
        'repo': '',
        'lastSyncedAt': '',
      });

      expect(previous.owner, 'acme');
      expect(previous.repo, 'portfolio');
      expect(current.owner, isNull);
      expect(current.repo, isNull);
      expect(current.lastSyncedAt, isNull);
    });

    test('workspace check snapshots are scoped to the selected project', () {
      final first = WorkspaceState(
        repositoryPath: r'C:\projects\first',
        currentBranch: 'main',
      );
      final second = WorkspaceState(
        repositoryPath: r'C:\projects\second',
        currentBranch: 'main',
      );

      expect(
          workspaceCheckSnapshot(first), isNot(workspaceCheckSnapshot(second)));
    });

    test('workspace state can clear a prior project commit selection', () {
      final selected = WorkspaceState(selectedCommitId: 'old-project-commit');

      expect(
        selected.copyWith(clearSelectedCommitId: true).selectedCommitId,
        isNull,
      );
    });
  });

  group('AntigravityIdentityTab', () {
    testWidgets('renders clean unauthenticated state with no personal identity',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AntigravityIdentityTab(
              user: null,
              isConnected: false,
              antigravityData: const {'connected': false, 'user': null},
              isSyncing: false,
              onSync: () {},
              onReauthenticate: () {},
              isDark: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Not connected'), findsOneWidget);
      expect(find.textContaining('olaaniishaambal@gmail.com'), findsNothing);
      expect(find.textContaining('Olani Shambel'), findsNothing);
    });

    testWidgets('renders authenticated user details from session',
        (tester) async {
      final session = ClerkUserSession(
        userId: 'usr_1',
        email: 'ada@otto.dev',
        fullName: 'Ada Lovelace',
        sessionToken: 'tok',
        jwt: 'jwt',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AntigravityIdentityTab(
              user: session,
              isConnected: true,
              isSyncing: false,
              onSync: () {},
              onReauthenticate: () {},
              isDark: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('ada@otto.dev'), findsOneWidget);
      expect(find.text('CONNECTED'), findsOneWidget);
    });
  });

  group('WindowsShellScreen Rebase ReorderableListView', () {
    test('rejects dependency-breaking order without changing the stack', () {
      final parent = AtomicCommitUnit(
        id: 'parent',
        summary: 'Tokenizer implementation',
        branchName: 'impl',
      );
      final child = AtomicCommitUnit(
        id: 'tests',
        summary: 'Tokenizer tests',
        branchName: 'tests',
        parentCommitId: 'parent',
      );
      final graph = StackDependencyGraph(commits: [parent, child]);
      final fakeGitRepo = _FakeGitRepository(graph);
      final container = ProviderContainer(
        overrides: [
          gitRepositoryProvider.overrideWithValue(fakeGitRepo),
          rebaseAndReorderStackUseCaseProvider.overrideWithValue(
            RebaseAndReorderStackUseCase(fakeGitRepo),
          ),
          workspaceProvider.overrideWith(
            (ref) => _FakeWorkspaceNotifier(
              WorkspaceState(stackGraph: graph),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(rebaseCanvasProvider).orderedCommitIds,
          ['parent', 'tests']);
      container.read(rebaseCanvasProvider.notifier).reorderCommit(1, 0);

      final state = container.read(rebaseCanvasProvider);
      expect(state.orderedCommitIds, ['parent', 'tests']);
      expect(state.isDirty, isFalse);
      expect(
          state.errorMessage, contains('depends on Tokenizer implementation'));
      expect(state.errorMessage, contains('No stack order was changed'));
      expect(fakeGitRepo.recordedRebaseOrders, isEmpty);
    });

    testWidgets('drag reorder prepares a review plan without running Git',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final commits = [
        AtomicCommitUnit(
          id: 'c1',
          summary: 'First independent commit',
          branchName: 'feat/first',
        ),
        AtomicCommitUnit(
          id: 'c2',
          summary: 'Second independent commit',
          branchName: 'feat/second',
        ),
        AtomicCommitUnit(
          id: 'c3',
          summary: 'Third independent commit',
          branchName: 'feat/third',
        ),
      ];
      final graph = StackDependencyGraph(commits: commits);
      final fakeGitRepo = _FakeGitRepository(graph);
      final mockApiClient = _buildMockApiClient(
        llmProvidersResponse: {
          'ok': true,
          'providers': <Map<String, dynamic>>[],
          'localClis': <Map<String, dynamic>>[],
        },
      );

      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(mockApiClient),
          gitRepositoryProvider.overrideWithValue(fakeGitRepo),
          rebaseAndReorderStackUseCaseProvider
              .overrideWithValue(RebaseAndReorderStackUseCase(fakeGitRepo)),
          workspaceProvider.overrideWith(
            (ref) => _FakeWorkspaceNotifier(
              WorkspaceState(
                stackGraph: graph,
                activeAgents: IdeAgentProfile.defaults,
              ),
            ),
          ),
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
          llmSelectorProvider.overrideWith((ref) => _FakeLlmSelectorNotifier()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(useMaterial3: true)
                .copyWith(splashFactory: NoSplash.splashFactory),
            home: const Scaffold(body: WindowsShellScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Rebase Playground tab via More menu
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rebase Playground'));
      await tester.pumpAndSettle();

      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(container.read(rebaseCanvasProvider).orderedCommitIds,
          ['c1', 'c2', 'c3']);

      // Drag first commit row down past the second commit row
      final firstRowText =
          find.textContaining('#1  feat: First independent commit');
      expect(firstRowText, findsOneWidget);
      await tester.timedDrag(
        firstRowText,
        const Offset(0, 100),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();

      expect(container.read(rebaseCanvasProvider).orderedCommitIds,
          ['c2', 'c1', 'c3']);
      expect(container.read(rebaseCanvasProvider).isDirty, isTrue);

      // Review the todo order before preparing it; Git remains external.
      await tester.tap(find.text('Preview rebase'));
      await tester.pumpAndSettle();

      expect(find.text('Review the proposed rebase order'), findsOneWidget);
      expect(find.text('Prepare todo plan'), findsOneWidget);
      expect(find.text('Apply rebase'), findsNothing);
      await tester.tap(find.text('Prepare todo plan'));
      await tester.pumpAndSettle();

      expect(find.text('Rebase plan'), findsOneWidget);
      expect(find.text('Review the order'), findsOneWidget);
      expect(fakeGitRepo.recordedRebaseOrders, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('WindowsShellScreen repository-scoped agent drafts', () {
    testWidgets(
        'restores text and caret per project and clears only sent draft',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final gitRepository =
          _FakeGitRepository(StackDependencyGraph(commits: const []));
      final workspace = _FakeWorkspaceNotifier(WorkspaceState(
        repositoryPath: r'C:\projects\alpha',
        repositoryName: 'alpha',
        currentBranch: 'main',
        verifiedBranch: 'main',
        localBranches: const ['main'],
      ));
      final apiClient = _buildMockApiClient(
        llmProvidersResponse: {
          'ok': true,
          'providers': <Map<String, dynamic>>[],
          'localClis': <Map<String, dynamic>>[],
        },
      );
      final container = ProviderContainer(overrides: [
        apiClientProvider.overrideWithValue(apiClient),
        gitRepositoryProvider.overrideWithValue(gitRepository),
        rebaseAndReorderStackUseCaseProvider.overrideWithValue(
          RebaseAndReorderStackUseCase(gitRepository),
        ),
        workspaceProvider.overrideWith((ref) => workspace),
        authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
        llmSelectorProvider.overrideWith((ref) => _FakeLlmSelectorNotifier()),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(useMaterial3: true)
              .copyWith(splashFactory: NoSplash.splashFactory),
          home: const Scaffold(body: WindowsShellScreen()),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agent chat'));
      await tester.pumpAndSettle();
      expect(find.text('0 changed files'), findsNothing,
          reason: 'Workspace branch and diff totals stay out of the top bar.');
      expect(find.textContaining(RegExp(r'^\d+ changed files?$')), findsNothing,
          reason: 'Diff totals stay out of the top bar.');
      expect(find.text('Slice checks not run'), findsNothing);
      final composer = find.byType(TextField);
      await tester.enterText(composer, 'alpha question');
      final alphaController = tester.widget<TextField>(composer).controller!;
      alphaController.selection = const TextSelection.collapsed(offset: 5);
      await tester.pump();

      final chat = tester.widget<WindowsAgentChatWorkspace>(
          find.byType(WindowsAgentChatWorkspace));
      final publishStatus =
          (chat.conversationContent as WindowsPlanJourney).onPlanStatus!;
      publishStatus('Checking the working tree…');
      await tester.tap(find.text('Checks').first);
      await tester.pumpAndSettle();
      expect(find.text('Checks'), findsWidgets);
      expect(
          find.byWidgetPredicate((w) =>
              w is TextField && identical(w.controller, alphaController)),
          findsNothing);
      expect(find.text('Plan checks · Checking the working tree…'),
          findsOneWidget);
      publishStatus('Parser passed');
      await tester.pumpAndSettle();
      expect(find.text('Plan checks · Parser passed'), findsOneWidget);
      publishStatus('Grouping updated · 2 slices ready to review.');
      await tester.pumpAndSettle();
      expect(
          find.text('Live plan · Grouping updated · 2 slices ready to review.'),
          findsOneWidget);
      await tester.tap(find.text('View plan'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<TextField>(composer).controller, same(alphaController));
      expect(
          tester.widget<TextField>(composer).controller!.value,
          const TextEditingValue(
            text: 'alpha question',
            selection: TextSelection.collapsed(offset: 5),
          ));

      container.read(rebaseCanvasProvider.notifier).selectBaseBranch('stale');
      expect(container.read(rebaseCanvasProvider).baseBranch, 'stale');
      workspace.openProject(r'C:\projects\beta');
      await tester.pumpAndSettle();
      expect(container.read(rebaseCanvasProvider).baseBranch, 'main');
      await tester.tap(find.text('Checks').first);
      await tester.pumpAndSettle();
      expect(find.text('View plan'), findsNothing);
      expect(find.text('Plan checks · Parser passed'), findsNothing);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agent chat'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
      await tester.enterText(composer, 'beta question');

      workspace.openProject(r'C:\projects\alpha');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(composer).controller!.text,
          'alpha question');

      workspace.openProject(r'C:\projects\beta');
      await tester.pumpAndSettle();
      expect(
          tester.widget<TextField>(composer).controller!.text, 'beta question');
      expect(tester.takeException(), isNull);
    });
  });

  group('WindowsShellScreen workspace branch switching', () {
    Future<ProviderContainer> pumpShell(
      WidgetTester tester, {
      required _FakeWorkspaceNotifier workspace,
      required _FakeGitRepository gitRepository,
    }) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final apiClient = _buildMockApiClient(
        llmProvidersResponse: {
          'ok': true,
          'providers': <Map<String, dynamic>>[],
          'localClis': <Map<String, dynamic>>[],
        },
      );
      final container = ProviderContainer(overrides: [
        apiClientProvider.overrideWithValue(apiClient),
        gitRepositoryProvider.overrideWithValue(gitRepository),
        rebaseAndReorderStackUseCaseProvider.overrideWithValue(
          RebaseAndReorderStackUseCase(gitRepository),
        ),
        workspaceProvider.overrideWith((ref) => workspace),
        authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
        llmSelectorProvider.overrideWith((ref) => _FakeLlmSelectorNotifier()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(useMaterial3: true)
              .copyWith(splashFactory: NoSplash.splashFactory),
          home: const Scaffold(body: WindowsShellScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('switches a clean workspace and shows the Figma outcome',
        (tester) async {
      final graph = StackDependencyGraph(commits: const []);
      final gitRepository = _FakeGitRepository(graph);
      final workspace = _FakeWorkspaceNotifier(WorkspaceState(
        repositoryPath: r'C:\otto',
        repositoryName: 'Otto',
        currentBranch: 'main',
        verifiedBranch: 'main',
        localBranches: const ['main', 'develop'],
      ));
      await pumpShell(tester,
          workspace: workspace, gitRepository: gitRepository);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch branch…'));
      await tester.pumpAndSettle();
      expect(find.text('Switch branch'), findsNWidgets(2));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('develop').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch branch').last);
      await tester.pumpAndSettle();

      expect(gitRepository.recordedBranchSwitches, ['develop']);
      expect(find.text('Branch switched'), findsOneWidget);
      expect(find.text('Otto · develop'), findsOneWidget);
      expect(find.text('View working changes'), findsOneWidget);
      await tester.tap(find.text('View working changes'));
      await tester.pumpAndSettle();
      expect(find.text('No uncommitted changes'), findsOneWidget);
      expect(find.text('Refresh working tree'), findsOneWidget);
    });

    testWidgets('missing repository shows the invalid repository Figma outcome',
        (tester) async {
      final gitRepository =
          _FakeGitRepository(StackDependencyGraph(commits: const []));
      final workspace = _FakeWorkspaceNotifier(WorkspaceState());
      await pumpShell(tester,
          workspace: workspace, gitRepository: gitRepository);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch branch…'));
      await tester.pumpAndSettle();

      expect(find.text('Not a Git repository'), findsOneWidget);
      expect(find.text('Invalid folder'), findsOneWidget);
      expect(find.text('Choose a repository first'), findsOneWidget);
      expect(find.text('Choose folder'), findsOneWidget);
      expect(gitRepository.recordedBranchSwitches, isEmpty);
    });
  });

  group('SettingsDialog CLI Detection Cards', () {
    testWidgets(
        'reflects mocked /api/llm/providers installed: false accurately',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final mockClient = _buildMockApiClient(
        llmProvidersResponse: {
          'ok': true,
          'providers': [
            {'id': 'antigravity', 'isConfigured': false},
            {'id': 'gemini', 'isConfigured': false},
          ],
          'localClis': [
            {
              'id': 'antigravity',
              'name': 'Google Antigravity',
              'installed': false,
              'binaryPath': '',
              'version': '',
              'subscription': 'Google AI Pro Plan (\$0 token fees)',
            },
            {
              'id': 'claude',
              'name': 'Claude Code',
              'installed': false,
              'binaryPath': '',
              'version': '',
              'subscription': 'Claude Pro / Team Subscription',
            },
            {
              'id': 'codex',
              'name': 'OpenAI Codex CLI',
              'installed': false,
              'binaryPath': '',
              'version': '',
              'subscription': 'OpenAI Subscription',
            },
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiClientProvider.overrideWithValue(mockClient),
            workspaceProvider.overrideWith(
                (ref) => _FakeWorkspaceNotifier(WorkspaceState())),
            authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
            llmSelectorProvider
                .overrideWith((ref) => _FakeLlmSelectorNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true)
                .copyWith(splashFactory: NoSplash.splashFactory),
            home: const Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI providers & BYOK'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Detected agy.exe'), findsNothing);
      expect(find.textContaining('v2.1.326'), findsNothing);
      expect(find.textContaining('Status: Not installed'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'renders installed binaryPath and version when localCli is installed',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final mockClient = _buildMockApiClient(
        llmProvidersResponse: {
          'ok': true,
          'providers': <Map<String, dynamic>>[],
          'localClis': [
            {
              'id': 'antigravity',
              'name': 'Google Antigravity',
              'installed': true,
              'binaryPath': r'C:\tools\agy.exe',
              'version': '2.0.1',
              'subscription': 'Google AI Pro Plan (\$0 token fees)',
            },
            {
              'id': 'claude',
              'name': 'Claude Code',
              'installed': false,
              'binaryPath': '',
              'version': '',
              'subscription': 'Claude Pro / Team Subscription',
            },
            {
              'id': 'codex',
              'name': 'OpenAI Codex CLI',
              'installed': false,
              'binaryPath': '',
              'version': '',
              'subscription': 'OpenAI Subscription',
            },
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiClientProvider.overrideWithValue(mockClient),
            workspaceProvider.overrideWith(
                (ref) => _FakeWorkspaceNotifier(WorkspaceState())),
            authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
            llmSelectorProvider
                .overrideWith((ref) => _FakeLlmSelectorNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true)
                .copyWith(splashFactory: NoSplash.splashFactory),
            home: const Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI providers & BYOK'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(r'Status: Installed (2.0.1) • C:\tools\agy.exe'),
        findsOneWidget,
      );
      expect(find.textContaining('Status: Not installed'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  });
}
