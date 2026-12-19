import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/presentation/providers/app_preferences_provider.dart';
import 'package:otto_frontend/presentation/platform/windows/desktop_controls.dart'
    show SurfaceAction;
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_settings_workspace.dart';
import 'package:otto_frontend/presentation/providers/app_update_provider.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _Preferences extends SecureStorageService {
  final data = <String, String>{};
  bool fail = false;
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    if (fail) throw StateError('Offline');
    data[key] = value;
  }
}

class _WorkspaceNotifier extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  _WorkspaceNotifier() : super(WorkspaceState());

  int refreshCount = 0;

  @override
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async => refreshCount++;

  @override
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AuthNotifier extends StateNotifier<AuthState> implements AuthNotifier {
  _AuthNotifier(AuthState initial) : super(initial);

  @override
  Future<void> checkActiveSession({bool silent = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UpdateNotifier extends StateNotifier<AppUpdateState>
    implements AppUpdateNotifier {
  _UpdateNotifier(AppUpdateState initial, {this.onCheck}) : super(initial);

  final AppUpdateState? Function()? onCheck;
  int checkCount = 0;
  int restartCount = 0;

  @override
  Future<void> checkForUpdates() async {
    checkCount++;
    final next = onCheck?.call();
    if (next != null) state = next;
  }

  @override
  Future<void> restartToUpdate() async {
    restartCount++;
    state = state.copyWith(phase: AppUpdatePhase.applying);
  }

  @override
  void applyPayload(Map<String, dynamic> payload) {
    state = AppUpdateState.fromJson(payload);
  }

  @override
  Future<void> refreshStatus() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  registerDesignFonts();
  const signedOut = AuthState(status: AuthStatus.unauthenticated);

  void setViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget harness({
    SecureStorageService? storage,
    AuthState auth = signedOut,
    AppUpdateState update = const AppUpdateState(),
    Future<bool> Function()? daemonHealthCheck,
    Future<bool> Function()? restartDaemon,
    Future<void> Function(ThemeMode mode)? saveTheme,
    Future<bool> Function(String url)? openExternalUrl,
    AppUpdateState? Function()? onCheck,
    _WorkspaceNotifier? workspace,
    VoidCallback? onSignIn,
    VoidCallback? onManageAccount,
  }) {
    final actualWorkspace = workspace ?? _WorkspaceNotifier();
    final updateNotifier = _UpdateNotifier(update, onCheck: onCheck);
    return ProviderScope(
      overrides: [
        if (storage != null) secureStorageProvider.overrideWithValue(storage),
        workspaceProvider.overrideWith((_) => actualWorkspace),
        authStateProvider.overrideWith((_) => _AuthNotifier(auth)),
        appUpdateProvider.overrideWith((_) => updateNotifier),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: !captureDesigns,
        theme: ThemeData.dark(useMaterial3: true)
            .copyWith(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: WindowsSettingsWorkspace(
            onManageAccount: onManageAccount ?? () {},
            onSignIn: onSignIn ?? () {},
            daemonHealthCheck: daemonHealthCheck ?? () async => true,
            restartDaemon: restartDaemon,
            saveTheme: saveTheme,
            openExternalUrl: openExternalUrl,
          ),
        ),
      ),
    );
  }

  testWidgets(
      'theme, accessibility and plan updates survive a new settings load',
      (tester) async {
    setViewport(tester);
    final storage = _Preferences();
    await tester.pumpWidget(harness(storage: storage));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('Theme');
    await tap('Choose theme');
    await tap('Light');
    await tap('All preferences');
    await tap('Accessibility');
    await tap('Larger text');
    await tap('Reduce motion');
    await tap('All preferences');
    await tap('Notifications');
    await tap('Plan check updates');
    final defaults = await DeviceDefaults.load(storage);
    expect(defaults.theme, ThemeMode.light);
    expect(defaults.motion, isTrue);
    expect(defaults.text, isTrue);
    expect(defaults.planUpdates, isFalse);
    storage.fail = true;
    await tap('Plan check updates');
    expect(find.text('Could not save. Try again.'), findsOneWidget);
    expect((await DeviceDefaults.load(storage)).planUpdates, isFalse);
  });

  testWidgets('account profile exposes GitHub connection and sign-in states',
      (tester) async {
    setViewport(tester);
    final session = ClerkUserSession(
      userId: 'user-1',
      email: 'olani@example.com',
      fullName: 'Olani O.',
      sessionToken: 'session',
      jwt: 'jwt',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    await tester.pumpWidget(harness(
      auth: AuthState(status: AuthStatus.authenticated, session: session),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();

    expect(find.text('Account profile'), findsOneWidget);
    await captureDesign(tester, '09');
    expect(find.text('GitHub access'), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Connect GitHub'), findsOneWidget);
    final heading = tester.getRect(find.text('Account profile'));
    final action = tester.getRect(find.text('Manage account'));
    expect(action.top - heading.bottom, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'settings navigation and preference cards expose button semantics',
      (tester) async {
    setViewport(tester);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    final account = tester
        .getSemantics(find.bySemanticsLabel(RegExp('^Account')))
        .getSemanticsData();
    expect(account.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(account.hasAction(SemanticsAction.tap), isTrue);

    final accessibility = tester
        .getSemantics(find.bySemanticsLabel(RegExp('^Accessibility')))
        .getSemanticsData();
    expect(accessibility.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(accessibility.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('connected daemon restart is confirmed before it runs',
      (tester) async {
    setViewport(tester);
    var restarts = 0;
    final workspace = _WorkspaceNotifier();
    await tester.pumpWidget(harness(
      daemonHealthCheck: () async => true,
      restartDaemon: () async {
        restarts++;
        return true;
      },
      workspace: workspace,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Restart daemon'));
    await tester.tap(find.text('Restart daemon'));
    await tester.pumpAndSettle();

    expect(find.text('Restart local daemon?'), findsOneWidget);
    expect(
        find.text('Active sessions may briefly disconnect.'), findsOneWidget);
    expect(restarts, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(restarts, 0);

    await tester.ensureVisible(find.text('Restart daemon'));
    await tester.tap(find.text('Restart daemon'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SurfaceAction, 'Restart daemon').last);
    await tester.pumpAndSettle();
    expect(restarts, 1);
    expect(workspace.refreshCount, 1);
  });

  testWidgets('disconnected daemon retries without restart confirmation',
      (tester) async {
    setViewport(tester);
    var restarts = 0;
    await tester.pumpWidget(harness(
      daemonHealthCheck: () async => false,
      restartDaemon: () async {
        restarts++;
        return true;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon'));
    await tester.pumpAndSettle();
    expect(find.text('Disconnected from this computer'), findsOneWidget);
    await tester.ensureVisible(find.text('Retry connection'));
    await tester.tap(find.text('Retry connection'));
    await tester.pumpAndSettle();
    expect(restarts, 1);
    expect(find.text('Restart local daemon?'), findsNothing);
    expect(find.text('Running on this computer'), findsOneWidget);
  });

  testWidgets('update available opens version details and verified URL',
      (tester) async {
    setViewport(tester);
    final opened = <String>[];
    await tester.pumpWidget(harness(
      update: const AppUpdateState(
        currentVersion: '1.0.0',
        latestVersion: '1.1.0',
        releaseNotes: 'Adds safer workspace switching.',
        releaseUrl: 'https://example.com/otto/releases/1.1.0',
      ),
      openExternalUrl: (url) async {
        opened.add(url);
        return true;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View update'));
    await tester.tap(find.text('View update').first);
    await tester.pumpAndSettle();

    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('1.1.0'), findsOneWidget);
    expect(find.text('Adds safer workspace switching.'), findsOneWidget);
    await tester.tap(find.text('View update'));
    await tester.pumpAndSettle();
    expect(opened, ['https://example.com/otto/releases/1.1.0']);
  });

  testWidgets('ready update supports install or restart later', (tester) async {
    setViewport(tester);
    final notifier = _UpdateNotifier(const AppUpdateState(
      phase: AppUpdatePhase.ready,
      currentVersion: '1.0.0',
      latestVersion: '1.1.0',
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        workspaceProvider.overrideWith((_) => _WorkspaceNotifier()),
        authStateProvider.overrideWith((_) => _AuthNotifier(signedOut)),
        appUpdateProvider.overrideWith((_) => notifier),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true)
            .copyWith(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: WindowsSettingsWorkspace(
            onManageAccount: () {},
            onSignIn: () {},
            daemonHealthCheck: () async => true,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local daemon'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View update'));
    await tester.tap(find.text('View update'));
    await tester.pumpAndSettle();
    expect(find.text('Update ready'), findsOneWidget);
    expect(find.text('Restart later'), findsOneWidget);
    expect(find.text('Restart later'), findsOneWidget);
    await tester.tap(find.text('Restart later'));
    await tester.pumpAndSettle();
    expect(find.text('Local daemon'), findsWidgets);

    await tester.ensureVisible(find.text('View update'));
    await tester.tap(find.text('View update'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restart to update'));
    await tester.pumpAndSettle();
    expect(notifier.restartCount, 1);
  });

  testWidgets('failed theme save keeps last saved value and can retry',
      (tester) async {
    setViewport(tester);
    var saves = 0;
    await tester.pumpWidget(harness(saveTheme: (mode) async {
      saves++;
      if (saves == 1) throw StateError('Preferences store unavailable');
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System').last);
    await tester.pumpAndSettle();

    expect(find.text('Theme change wasn’t saved'), findsOneWidget);
    expect(find.text('Dark · last saved'), findsOneWidget);
    expect(find.text('System · available to retry'), findsOneWidget);
    expect(
        find.textContaining('Preferences store unavailable'), findsOneWidget);
    await tester.tap(find.text('Retry theme change'));
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Stacked PRs · Sample project / main'), findsOneWidget);
    expect(find.textContaining('Otto / main'), findsNothing);
    expect(find.text('System'), findsOneWidget);
  });
}
