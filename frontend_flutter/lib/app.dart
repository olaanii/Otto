import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/platform/daemon_supervisor.dart';
import 'core/platform/hotkey_service.dart';
import 'core/platform/tray_service.dart';
import 'core/platform/window_manager_service.dart';
import 'core/theme/app_theme.dart';
import 'presentation/platform/windows/windows_shell_screen.dart';
import 'presentation/providers/auth_state_provider.dart';
import 'presentation/providers/hotkey_hud_provider.dart';
import 'presentation/providers/llm_selector_provider.dart';
import 'presentation/providers/workspace_provider.dart';
import 'presentation/screens/clerk_sign_in_screen.dart';
import 'presentation/screens/hud_overlay_window.dart';

/// Main Windows desktop application widget rendering the Windows 11 Fluent UI.
/// Supports local-first desktop execution while honoring real authenticated
/// [AuthStatus] state and explicit sign-in navigation (without fake sessions).
class OttoApp extends ConsumerStatefulWidget {
  const OttoApp({super.key});

  @override
  ConsumerState<OttoApp> createState() => _OttoAppState();
}

class _OttoAppState extends ConsumerState<OttoApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: _handleExitRequested,
    );

    // Ensure global hotkey listener (`Ctrl+Shift+K`) is active from startup.
    ref.read(hotkeyHudProvider);

    // Bind interactive tray actions that require Riverpod state access.
    TrayService.instance.setCallbacks(
      onOpenOtto: WindowManagerService.instance.showAndFocus,
      onToggleHud: _handleTrayToggleHud,
      onRestartDaemon: _handleTrayRestartDaemon,
      onQuit: WindowManagerService.instance.quitApplication,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<AppExitResponse> _handleExitRequested() async {
    await HotkeyService.instance.dispose();
    await TrayService.instance.dispose();
    await DaemonSupervisor.instance.stopManagedDaemon();
    return AppExitResponse.exit;
  }

  Future<void> _handleTrayToggleHud() async {
    await WindowManagerService.instance.showAndFocus();
    if (!mounted) return;
    await ref.read(hotkeyHudProvider.notifier).toggleHud();
  }

  Future<void> _handleTrayRestartDaemon() async {
    final ok = await DaemonSupervisor.instance.restartDaemon();
    if (ok && mounted) {
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      await ref.read(authStateProvider.notifier).checkActiveSession();
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);

    ref.listen<AuthState>(authStateProvider, (previous, next) {
      final wasAuthed = previous?.isAuthenticated ?? false;
      if (!wasAuthed && next.isAuthenticated) {
        unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
        unawaited(ref.read(llmSelectorProvider.notifier).loadProviders());
      }
    });

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Otto - Atomic PR & Git Stacking',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme.copyWith(platform: TargetPlatform.windows),
      darkTheme: AppTheme.darkTheme.copyWith(platform: TargetPlatform.windows),
      themeMode: ThemeMode.dark,
      routes: {
        '/workspace': (_) => const WindowsShellScreen(initialSessionLauncher: true),
        '/hud': (_) => const HudOverlayWindow(),
        '/sign-in': (_) => const ClerkSignInScreen(),
      },
      // Local-first desktop flow: launch directly into Session Launcher without a forced
      // login gate or fabricated user session; authenticated state flows from
      // [authState] when the user signs in via `/sign-in`.
      home: authState.status == AuthStatus.authenticated && !authState.isAuthenticated
          ? const ClerkSignInScreen()
          : const WindowsShellScreen(initialSessionLauncher: true),
    );
  }
}
