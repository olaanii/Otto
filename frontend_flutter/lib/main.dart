import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/platform/daemon_supervisor.dart';
import 'core/platform/tray_service.dart';
import 'core/platform/window_manager_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Resolve daemon lockfile (%LOCALAPPDATA%\Otto\daemon.json) and supervise
  // the bundled Otto.exe daemon if not already running.
  await DaemonSupervisor.instance.ensureRunning(
    startupTimeout: const Duration(seconds: 3),
  );

  // Initialize Windows system tray menu before window setup so close-to-tray
  // knows whether tray integration is active.
  await TrayService.instance.initialize(
    onOpenOtto: WindowManagerService.instance.showAndFocus,
    onRestartDaemon: DaemonSupervisor.instance.restartDaemon,
    onQuit: WindowManagerService.instance.quitApplication,
  );

  // Initialize desktop window customizations (frameless design for Moonjar custom titlebar)
  await WindowManagerService.instance.initializeDesktopWindow();

  runApp(
    const ProviderScope(
      child: OttoApp(),
    ),
  );
}
