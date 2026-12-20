import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';
import 'package:otto_frontend/presentation/screens/settings_dialog.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/presentation/providers/app_preferences_provider.dart';

class _MemorySecureStorage extends SecureStorageService {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _FakeApiClient implements ApiClient {
  @override
  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      data: <String, dynamic>{'ok': false} as T,
    );
  }

  @override
  Future<Response<T>> post<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      data: <String, dynamic>{'ok': true} as T,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWorkspaceNotifier extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  GuardrailPolicy? savedPolicy;

  _FakeWorkspaceNotifier() : super(WorkspaceState());

  @override
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async {
    savedPolicy = policy;
    state = state.copyWith(guardrailPolicy: policy);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  _FakeAuthNotifier([AuthState initial = const AuthState()]) : super(initial);

  @override
  Future<void> checkActiveSession({bool silent = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLlmNotifier extends StateNotifier<LlmSelectorState>
    implements LlmSelectorNotifier {
  _FakeLlmNotifier() : super(LlmSelectorState());

  @override
  Future<void> loadProviders() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Widget buildHarness({
    required _FakeWorkspaceNotifier workspaceNotifier,
    SecureStorageService? storage,
    AuthState authState = const AuthState(),
    int initialSection = 0,
    int initialTab = 0,
    Future<bool> Function()? daemonHealthCheck,
    Future<bool> Function()? daemonRestart,
    Future<void> Function(GuardrailPolicy policy)? guardrailSettingsSave,
  }) {
    return ProviderScope(
      overrides: [
        if (storage != null) secureStorageProvider.overrideWithValue(storage),
        apiClientProvider.overrideWithValue(_FakeApiClient()),
        workspaceProvider.overrideWith((_) => workspaceNotifier),
        authStateProvider.overrideWith((_) => _FakeAuthNotifier(authState)),
        llmSelectorProvider.overrideWith((_) => _FakeLlmNotifier()),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true)
            .copyWith(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: SettingsDialog(
              initialSection: initialSection,
              initialTab: initialTab,
              daemonHealthCheck: daemonHealthCheck,
              daemonRestart: daemonRestart,
              guardrailSettingsSave: guardrailSettingsSave),
        ),
      ),
    );
  }

  void setDesktopViewport(WidgetTester tester,
      [Size size = const Size(1280, 800)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('renders header, all 4 tabs, and Overview by default',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    expect(find.text('Settings & Profile'), findsOneWidget);
    expect(find.text('Preferences'), findsNWidgets(2));
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Atomic Guardrails'), findsOneWidget);
    expect(find.text('GitHub & Clerk Auth'), findsOneWidget);
    expect(find.text('AI providers & BYOK'), findsOneWidget);

    expect(find.text('LLM Gateway (Optional AI Refinement)'), findsOneWidget);
    expect(
        find.text('Deterministic Guardrails (\$0 Token Cost)'), findsOneWidget);
    expect(find.text('Max LOC per commit'), findsOneWidget);
    expect(find.text('Max files per commit'), findsOneWidget);
  });

  testWidgets(
      'switches to AI providers & BYOK tab and toggles CLI / BYOK modes',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    await tester.tap(find.text('AI providers & BYOK'));
    await tester.pumpAndSettle();

    expect(find.text('AI connections'), findsOneWidget);
    expect(find.text('Google Antigravity CLI'), findsOneWidget);
    expect(find.text('Claude Code CLI'), findsOneWidget);
    expect(find.text('OpenAI Codex CLI'), findsOneWidget);

    await tester.ensureVisible(find.text('Bring your own key (BYOK)'));
    await tester.tap(find.text('Bring your own key (BYOK)'));
    await tester.pumpAndSettle();

    expect(find.text('Google AI Studio (Gemini)'), findsOneWidget);
    expect(find.text('Local Ollama endpoint'), findsOneWidget);
  });

  testWidgets('AI connection cards reflow without overflow in a narrow window',
      (tester) async {
    setDesktopViewport(tester, const Size(480, 720));
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: _FakeWorkspaceNotifier(),
      initialTab: 3,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Google Antigravity CLI'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Bring your own key (BYOK)'));
    await tester.pumpAndSettle();

    expect(find.text('Google AI Studio (Gemini)'), findsOneWidget);
    expect(find.text('Local Ollama endpoint'), findsOneWidget);
    expect(find.text('Save Ollama'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI connection mode is restored when settings reopens',
      (tester) async {
    setDesktopViewport(tester);
    final storage = _MemorySecureStorage();
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: _FakeWorkspaceNotifier(),
      storage: storage,
      initialTab: 3,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bring your own key (BYOK)'));
    await tester.pumpAndSettle();
    expect(storage.values[DeviceSetting.aiConnectionMode.key], 'byok');

    await tester.pumpWidget(buildHarness(
      workspaceNotifier: _FakeWorkspaceNotifier(),
      storage: storage,
      initialTab: 3,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Google AI Studio (Gemini)'), findsOneWidget);
    expect(find.text('Google Antigravity CLI'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'switches to GitHub & Clerk Auth tab, toggles token visibility, shows scopes',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    await tester.tap(find.text('GitHub & Clerk Auth'));
    await tester.pumpAndSettle();

    expect(find.text('Connect your GitHub account'), findsOneWidget);
    expect(find.text('Personal access token'), findsOneWidget);
    expect(find.text('Connect with token'), findsOneWidget);
    expect(find.text('Detect GitHub CLI'), findsOneWidget);
    expect(find.text('repo'), findsOneWidget);
    expect(find.text('workflow'), findsOneWidget);
    expect(find.text('read:user'), findsOneWidget);

    final fieldBefore = tester.widget<TextField>(find.byType(TextField));
    expect(fieldBefore.obscureText, isTrue);

    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();

    final fieldAfter = tester.widget<TextField>(find.byType(TextField));
    expect(fieldAfter.obscureText, isFalse);
  });

  testWidgets('switches to Atomic Guardrails tab and saves updated policy',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    await tester.ensureVisible(find.text('Atomic Guardrails'));
    await tester.tap(find.text('Atomic Guardrails'));
    await tester.pumpAndSettle();

    expect(
        find.text('Atomic commit guardrails (Otto protocol)'), findsOneWidget);
    expect(find.text('80 LOC (default 80)'), findsOneWidget);
    expect(find.text('3 files'), findsOneWidget);
    expect(find.text('Enforce conventional commits'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pump();

    await tester.tap(find.text('Save guardrail settings'));
    await tester.pumpAndSettle();

    expect(ws.savedPolicy, isNotNull);
    expect(ws.savedPolicy!.maxLocPerCommit, 80);
    expect(ws.savedPolicy!.maxFilesPerCommit, 3);
    expect(ws.savedPolicy!.enforceConventionalCommits, isFalse);
  });

  testWidgets('guardrail save failure keeps draft values and can be retried',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    var attempts = 0;
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: ws,
      guardrailSettingsSave: (_) async {
        attempts++;
        if (attempts == 1) throw StateError('Settings store is unavailable');
      },
    ));
    await tester.pump();

    await tester.ensureVisible(find.text('Atomic Guardrails'));
    await tester.tap(find.text('Atomic Guardrails'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Save guardrail settings'));
    await tester.pumpAndSettle();

    expect(find.text('Guardrails were not saved'), findsOneWidget);
    expect(
        find.textContaining('Settings store is unavailable'), findsOneWidget);
    expect(find.text('Save guardrail settings'), findsOneWidget);
    expect(ws.savedPolicy, isNull);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.textContaining('Guardrails saved'), findsOneWidget);
    expect(ws.savedPolicy, isNotNull);
    expect(ws.savedPolicy!.enforceConventionalCommits, isFalse);
  });

  testWidgets('renders cleanly without overflow on compact viewport',
      (tester) async {
    setDesktopViewport(tester, const Size(480, 720));
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the signed-out account state and sign-in action',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    await tester.tap(find.text('Account').first);
    await tester.pumpAndSettle();

    expect(find.text('Signed out'), findsOneWidget);
    expect(find.text('Sign in to access account settings'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the preferences shortcuts and preserves existing settings',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    expect(find.text('Manage Otto on this device'), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Accessibility'), findsOneWidget);
    expect(find.text('Keyboard shortcuts'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('LLM Gateway (Optional AI Refinement)'), findsOneWidget);
  });

  testWidgets('shows signed-in profile details and GitHub connection state',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    final session = ClerkUserSession(
      userId: 'user-1',
      email: 'olani@example.com',
      fullName: 'Olani O.',
      sessionToken: 'session-token',
      jwt: 'jwt',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      isGithubConnected: true,
      githubUsername: 'olani-dev',
    );
    await tester.pumpWidget(buildHarness(
        workspaceNotifier: ws,
        authState:
            AuthState(status: AuthStatus.authenticated, session: session)));
    await tester.pump();
    await tester.tap(find.text('Account').first);
    await tester.pumpAndSettle();

    expect(find.text('Account profile'), findsOneWidget);
    expect(find.text('Olani O.'), findsOneWidget);
    expect(find.text('olani@example.com'), findsOneWidget);
    expect(find.text('Connected · @olani-dev'), findsOneWidget);
    expect(find.text('Manage account'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Manage account'));
    await tester.pumpAndSettle();
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('shows daemon health and retries the connection', (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    var restartCalls = 0;
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: ws,
      daemonHealthCheck: () async => false,
      daemonRestart: () async {
        restartCalls++;
        return true;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon').first);
    await tester.pumpAndSettle();

    expect(find.text('Disconnected from this computer'), findsOneWidget);
    expect(find.text('Retry connection'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);

    await tester.tap(find.text('Retry connection'));
    await tester.pumpAndSettle();
    expect(restartCalls, 1);
    expect(find.text('Running on this computer'), findsOneWidget);
    expect(find.text('Otto daemon is running.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('daemon settings fit a narrow dialog without overflow',
      (tester) async {
    setDesktopViewport(tester, const Size(640, 600));
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: _FakeWorkspaceNotifier(),
      initialSection: 2,
      daemonHealthCheck: () async => true,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Running on this computer'), findsOneWidget);
    expect(find.text('View daemon status'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens directly to the requested daemon or GitHub section',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: ws,
      initialSection: 2,
      initialTab: 2,
      daemonHealthCheck: () async => false,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Local daemon'), findsAtLeastNWidgets(2));
    expect(find.text('Disconnected from this computer'), findsOneWidget);

    await tester.tap(find.text('Preferences').first);
    await tester.pumpAndSettle();
    expect(find.text('Connect your GitHub account'), findsOneWidget);
  });

  testWidgets('confirms restart only when the daemon is already connected',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    var restartCalls = 0;
    await tester.pumpWidget(buildHarness(
      workspaceNotifier: ws,
      daemonHealthCheck: () async => true,
      daemonRestart: () async {
        restartCalls++;
        return true;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restart daemon'));
    await tester.pumpAndSettle();

    expect(find.text('Restart local daemon?'), findsOneWidget);
    expect(
        find.text('Active sessions may briefly disconnect.'), findsOneWidget);
    expect(restartCalls, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(restartCalls, 0);

    await tester.tap(find.text('Restart daemon'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restart daemon').last);
    await tester.pumpAndSettle();
    expect(restartCalls, 1);
    expect(find.text('Otto daemon is running.'), findsOneWidget);
  });
}
