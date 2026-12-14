import 'readiness_check_stub.dart'
    if (dart.library.io) 'readiness_check_io.dart' as platform;

/// Results of checks performed after an interactive sign-in.
class ReadinessResult {
  final bool daemonHealthy;
  final bool gitAvailable;

  const ReadinessResult(
      {required this.daemonHealthy, required this.gitAvailable});
  bool get ready => daemonHealthy && gitAvailable;
}

Future<ReadinessResult> checkDesktopReadiness() =>
    platform.checkDesktopReadiness();
