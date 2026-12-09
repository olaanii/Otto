import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';
import 'package:otto_frontend/presentation/screens/settings_dialog.dart';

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
  void updateGuardrailPolicy(GuardrailPolicy policy) {
    savedPolicy = policy;
    state = state.copyWith(guardrailPolicy: policy);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  _FakeAuthNotifier() : super(const AuthState());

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
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(_FakeApiClient()),
        workspaceProvider.overrideWith((_) => workspaceNotifier),
        authStateProvider.overrideWith((_) => _FakeAuthNotifier()),
        llmSelectorProvider.overrideWith((_) => _FakeLlmNotifier()),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: const Scaffold(
          body: SettingsDialog(),
        ),
      ),
    );
  }

  void setDesktopViewport(WidgetTester tester, [Size size = const Size(1280, 800)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('renders header, all 4 tabs, and LLM Providers & BYOK by default',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    expect(find.text('Settings & Profile'), findsOneWidget);
    expect(find.text('Preferences'), findsOneWidget);
    expect(find.text('LLM Providers & BYOK'), findsOneWidget);
    expect(find.text('Atomic Guardrails'), findsOneWidget);
    expect(find.text('GitHub & Clerk Auth'), findsOneWidget);
    expect(find.text('Daemon (:3000)'), findsOneWidget);

    expect(find.text('LLM Gateway (Optional AI Refinement)'), findsOneWidget);
    expect(find.text('Deterministic Guardrails (\$0 Token Cost)'), findsOneWidget);
    expect(find.text('Max LOC per commit'), findsOneWidget);
    expect(find.text('Max files per commit'), findsOneWidget);
  });

  testWidgets('switches to Daemon (:3000) tab and toggles CLI / BYOK modes',
      (tester) async {
    setDesktopViewport(tester);
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    await tester.tap(find.text('Daemon (:3000)'));
    await tester.pumpAndSettle();

    expect(find.text('Dual-engine AI architecture'), findsOneWidget);
    expect(find.text('Google Antigravity (Google AI Pro plan)'), findsOneWidget);
    expect(find.text('Claude Code CLI (Claude Pro / Team)'), findsOneWidget);
    expect(find.text('OpenAI Codex CLI'), findsOneWidget);

    await tester.ensureVisible(find.text('Bring your own key (BYOK)'));
    await tester.tap(find.text('Bring your own key (BYOK)'));
    await tester.pumpAndSettle();

    expect(find.text('Google AI Studio (Gemini Free Tier)'), findsOneWidget);
    expect(find.text('Local Ollama Endpoint (100% Free / Offline)'), findsOneWidget);
  });

  testWidgets('switches to GitHub & Clerk Auth tab, toggles token visibility, shows scopes',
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

    expect(find.text('Atomic commit guardrails (Otto protocol)'), findsOneWidget);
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

  testWidgets('renders cleanly without overflow on compact viewport',
      (tester) async {
    setDesktopViewport(tester, const Size(480, 720));
    final ws = _FakeWorkspaceNotifier();
    await tester.pumpWidget(buildHarness(workspaceNotifier: ws));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
