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
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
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
  StackDependencyGraph currentGraph;

  _FakeGitRepository(this.currentGraph);

  @override
  Future<({List<FileDiff> uncommittedDiffs, StackDependencyGraph stackGraph, String currentBranch})>
      fetchWorkspaceState() async {
    return (
      uncommittedDiffs: const <FileDiff>[],
      stackGraph: currentGraph,
      currentBranch: 'main',
    );
  }

  @override
  Future<String> getRawDiff() async => '';

  @override
  Future<AtomicCommitUnit> createAtomicCommit({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<AtomicCommitUnit>> splitCommit({
    required String commitId,
    required List<List<DiffHunk>> partitionedHunks,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<StackDependencyGraph> rebaseAndReorderStack(List<String> orderedCommitIds) async {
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

class _FakeWorkspaceNotifier extends StateNotifier<WorkspaceState> implements WorkspaceNotifier {
  _FakeWorkspaceNotifier(super.state);

  @override
  Future<void> refreshWorkspace() async {}

  @override
  void selectCommit(String? commitId) => state = state.copyWith(selectedCommitId: commitId);

  @override
  void updateGuardrailPolicy(GuardrailPolicy policy) =>
      state = state.copyWith(guardrailPolicy: policy);

  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
  }) async =>
      null;

  @override
  Future<bool> pushStack() async => true;
}

class _FakeAuthNotifier extends StateNotifier<AuthState> implements AuthNotifier {
  _FakeAuthNotifier([AuthState? initial])
      : super(initial ?? const AuthState(status: AuthStatus.unauthenticated));

  @override
  Future<void> checkActiveSession({bool silent = false}) async {}

  @override
  Future<bool> signInWithTicket(String ticket) async => true;

  @override
  Future<void> signOut() async => state = const AuthState(status: AuthStatus.unauthenticated);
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
  Future<List<AtomicCommitUnit>> refineUncommittedDiffs({String? instructions}) async => [];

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
                  {'connected': false, 'owner': '', 'repo': '', 'lastSyncedAt': ''},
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
  group('URL & Pull Request Helpers', () {
    test('isSafeExternalHttpUrl permits only http and https schemes', () {
      expect(isSafeExternalHttpUrl('https://github.com/org/repo/pull/12'), isTrue);
      expect(isSafeExternalHttpUrl('http://localhost:3000/agents/authorize'), isTrue);
      expect(isSafeExternalHttpUrl('javascript:alert(1)'), isFalse);
      expect(isSafeExternalHttpUrl('file:///C:/Windows/System32/calc.exe'), isFalse);
      expect(isSafeExternalHttpUrl('cmd://foo'), isFalse);
      expect(isSafeExternalHttpUrl(''), isFalse);
    });

    test('resolvePullRequestUrl constructs real PR or repo URL without /pulls fallback', () {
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
  });

  group('AntigravityIdentityTab', () {
    testWidgets('renders clean unauthenticated state with no personal identity', (tester) async {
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

    testWidgets('renders authenticated user details from session', (tester) async {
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
    testWidgets('drag reorder updates rebaseCanvasProvider and Apply rebase submits reordered IDs',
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
            theme: ThemeData.dark(useMaterial3: true),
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
      expect(container.read(rebaseCanvasProvider).orderedCommitIds, ['c1', 'c2', 'c3']);

      // Drag first commit row down past the second commit row
      final firstRowText = find.textContaining('c1  First independent commit');
      expect(firstRowText, findsOneWidget);
      await tester.timedDrag(
        firstRowText,
        const Offset(0, 100),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();

      expect(container.read(rebaseCanvasProvider).orderedCommitIds, ['c2', 'c1', 'c3']);
      expect(container.read(rebaseCanvasProvider).isDirty, isTrue);

      // Submit Apply rebase and verify reordered commit IDs are passed to repository
      await tester.tap(find.text('Apply rebase'));
      await tester.pumpAndSettle();

      expect(fakeGitRepo.recordedRebaseOrders, [
        ['c2', 'c1', 'c3'],
      ]);
      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsDialog CLI Detection Cards', () {
    testWidgets('reflects mocked /api/llm/providers installed: false accurately', (tester) async {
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
            workspaceProvider.overrideWith((ref) => _FakeWorkspaceNotifier(WorkspaceState())),
            authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
            llmSelectorProvider.overrideWith((ref) => _FakeLlmSelectorNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Daemon (:3000)'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Detected agy.exe'), findsNothing);
      expect(find.textContaining('v2.1.326'), findsNothing);
      expect(find.textContaining('Status: Not installed'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders installed binaryPath and version when localCli is installed',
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
            workspaceProvider.overrideWith((ref) => _FakeWorkspaceNotifier(WorkspaceState())),
            authStateProvider.overrideWith((ref) => _FakeAuthNotifier()),
            llmSelectorProvider.overrideWith((ref) => _FakeLlmSelectorNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const Scaffold(body: SettingsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Daemon (:3000)'));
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
