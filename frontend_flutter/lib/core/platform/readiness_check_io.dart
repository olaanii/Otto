import 'dart:async';
import 'dart:io';

import 'daemon_supervisor.dart';
import 'readiness_check.dart';

Future<ReadinessResult> checkDesktopReadiness() async {
  final daemon = DaemonSupervisor.instance.isHealthy();
  final git = _gitAvailable();
  return ReadinessResult(daemonHealthy: await daemon, gitAvailable: await git);
}

Future<bool> _gitAvailable() async {
  try {
    final result = await Process.run('git', ['--version'])
        .timeout(const Duration(seconds: 5));
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}
