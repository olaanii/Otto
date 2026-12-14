import 'readiness_check.dart';

Future<ReadinessResult> checkDesktopReadiness() async =>
    const ReadinessResult(daemonHealthy: false, gitAvailable: false);
