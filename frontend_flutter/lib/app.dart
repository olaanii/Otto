import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/platform/daemon_supervisor.dart';
import 'core/platform/hotkey_service.dart';
import 'core/platform/readiness_check.dart';
import 'core/platform/tray_service.dart';
import 'core/platform/window_manager_service.dart';
import 'core/theme/app_theme.dart';
import 'presentation/platform/android/android_shell_screen.dart';
import 'presentation/platform/ios/ios_shell_screen.dart';
import 'presentation/platform/linux_shell_screen.dart';
import 'presentation/platform/macos_shell_screen.dart';
import 'presentation/platform/windows/windows_shell_screen.dart';
import 'presentation/providers/auth_state_provider.dart';
import 'presentation/providers/app_preferences_provider.dart';
import 'presentation/providers/hotkey_hud_provider.dart';
import 'presentation/providers/llm_selector_provider.dart';
import 'presentation/providers/workspace_provider.dart';
import 'presentation/screens/clerk_sign_in_screen.dart';
import 'presentation/screens/auth_readiness_screen.dart';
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
  bool _checkingReadiness = false;
  ReadinessResult? _readinessResult;
  int _readinessGeneration = 0;

  bool get _isDesktop =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux =>
          true,
        _ => false,
      };

  Future<void> _checkReadiness() async {
    final generation = ++_readinessGeneration;
    setState(() {
      _checkingReadiness = true;
      _readinessResult = null;
    });
    final result = await checkDesktopReadiness();
    if (!mounted ||
        generation != _readinessGeneration ||
        !ref.read(authStateProvider).isAuthenticated) return;
    if (result.ready) {
      // Refresh the selected repository before entering the shell so the first
      // authenticated screen can open it directly instead of showing the picker.
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (!mounted ||
          generation != _readinessGeneration ||
          !ref.read(authStateProvider).isAuthenticated) return;
      // Keep the confirmation visible briefly before opening the workspace.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!mounted ||
          generation != _readinessGeneration ||
          !ref.read(authStateProvider).isAuthenticated) return;
      setState(() => _checkingReadiness = false);
    } else {
      setState(() => _readinessResult = result);
    }
  }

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
      onQuit: WindowManagerService.instance.requestQuit,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<AppExitResponse> _handleExitRequested() async {
    if (!await WindowManagerService.instance.confirmQuit()) {
      return AppExitResponse.cancel;
    }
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
    final themeMode = ref.watch(appThemeModeProvider);
    final reduce = ref.watch(reducedMotionProvider);
    final larger = ref.watch(largeTextProvider);
    final windows = defaultTargetPlatform == TargetPlatform.windows;

    ref.listen<AuthState>(authStateProvider, (previous, next) {
      final wasAuthed = previous?.isAuthenticated ?? false;
      if (!wasAuthed && next.isAuthenticated) {
        unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
        unawaited(ref.read(llmSelectorProvider.notifier).loadProviders());
        final interactive = ref.read(interactiveSignInProvider);
        ref.read(interactiveSignInProvider.notifier).state = false;
        if (interactive && _isDesktop) {
          unawaited(_checkReadiness());
        }
      } else if (wasAuthed && !next.isAuthenticated) {
        _readinessGeneration++;
        _checkingReadiness = false;
        _readinessResult = null;
      }
    });
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Otto - Atomic PR & Git Stacking',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme.copyWith(platform: defaultTargetPlatform),
      darkTheme: AppTheme.darkTheme.copyWith(platform: defaultTargetPlatform),
      themeMode: windows ? ThemeMode.dark : themeMode,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final light = themeMode == ThemeMode.light ||
            (themeMode == ThemeMode.system &&
                media.platformBrightness == Brightness.light);
        // The native Windows controls have a fixed dark base. Reflect the
        // luminance of that palette while retaining the hue of diff markers.
        final content = windows
            ? ColorFiltered(
                colorFilter: ColorFilter.matrix(light
                    ? const [
                        .5748,
                        -1.4304,
                        -.1444,
                        0,
                        255,
                        -.4252,
                        -.4304,
                        -.1444,
                        0,
                        255,
                        -.4252,
                        -1.4304,
                        .8556,
                        0,
                        255,
                        0,
                        0,
                        0,
                        1,
                        0,
                      ]
                    : const [
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                      ]),
                child: child!)
            : child!;
        return MediaQuery(
            data: media.copyWith(
              disableAnimations: media.disableAnimations || reduce,
              textScaler: larger
                  ? media.textScaler.clamp(minScaleFactor: 1.15)
                  : media.textScaler,
            ),
            child: content);
      },
      routes: {
        '/workspace': (_) => authState.isAuthenticated
            ? _buildNativePlatformShell()
            : const ClerkSignInScreen(),
        '/hud': (_) => authState.isAuthenticated
            ? const HudOverlayWindow()
            : const ClerkSignInScreen(),
        '/sign-in': (_) => const ClerkSignInScreen(),
      },
      // Strict fail-closed auth gate: never enter the application shell
      // unless the user holds a verified, non-expired session.
      home: _buildHome(authState),
    );
  }

  Widget _buildHome(AuthState authState) {
    if (authState.isAuthenticated) {
      if (_checkingReadiness) {
        return AuthReadinessScreen(
            result: _readinessResult, onRetry: _checkReadiness);
      }
      return _buildNativePlatformShell();
    }
    if (authState.status == AuthStatus.initial) {
      return const _AuthBootstrapScreen();
    }
    return const ClerkSignInScreen();
  }

  Widget _buildNativePlatformShell() {
    final repositoryPath = ref.read(workspaceProvider).repositoryPath;
    final hasSelectedRepository = repositoryPath.isNotEmpty;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows =>
        WindowsShellScreen(initialSessionLauncher: !hasSelectedRepository),
      TargetPlatform.macOS => const MacosShellScreen(),
      TargetPlatform.linux => const LinuxShellScreen(),
      TargetPlatform.iOS => const CupertinoTheme(
          data: CupertinoThemeData(),
          child: IosShellScreen(),
        ),
      TargetPlatform.android ||
      TargetPlatform.fuchsia =>
        const AndroidShellScreen(),
    };
  }
}

class _AuthBootstrapScreen extends StatelessWidget {
  const _AuthBootstrapScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF0B0E14),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Color(0xFF60CDFF),
              ),
            ),
            SizedBox(height: 16),
            Text(
              'Verifying Otto session...',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
