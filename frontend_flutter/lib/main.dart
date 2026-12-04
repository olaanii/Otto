import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/platform/window_manager_service.dart';

Future<void> _ensureDaemonRunning() async {
  final client = HttpClient();
  try {
    client.connectionTimeout = const Duration(milliseconds: 400);
    final req = await client.getUrl(Uri.parse('http://localhost:3000/api/antigravity/status'));
    final resp = await req.close();
    if (resp.statusCode == 200) return;
  } catch (_) {
  } finally {
    client.close(force: true);
  }

  final exeDir = File(Platform.resolvedExecutable).parent.path;
  final sep = Platform.pathSeparator;
  final candidates = [
    '$exeDir${sep}Otto.exe',
    '$exeDir$sep..$sep..${sep}Otto.exe',
    r'..\..\..\..\Otto.exe',
  ];
  for (final path in candidates) {
    if (File(path).existsSync()) {
      try {
        await Process.start(
          path,
          ['--daemon-only'],
          mode: ProcessStartMode.detached,
          workingDirectory: File(path).parent.path,
        );
        break;
      } catch (_) {}
    }
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _ensureDaemonRunning();

  // Initialize desktop window customizations (frameless design for Moonjar custom titlebar)
  await WindowManagerService.instance.initializeDesktopWindow();

  runApp(
    const ProviderScope(
      child: OttoApp(),
    ),
  );
}
