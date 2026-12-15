import 'package:flutter/foundation.dart';
import '../../../core/platform/slice_check_runner.dart';

/// The plan owns the run. Opening or closing the preview cannot restart tests.
class PlanChecks extends ChangeNotifier {
  PlanChecks(
      {required this.runner, required this.repository, required this.verify});

  final SliceCheckRunner runner;
  final String repository;
  final Future<bool> Function() verify;
  SliceCheckCancellation? _token;
  SliceCheckResult? result;
  Set<String>? selection;
  bool stale = false;
  bool _disposed = false;
  bool get running => _token != null;

  void stop() => _token?.cancel();

  void invalidate() {
    if (_disposed || stale) return;
    stale = true;
    result = null;
    stop();
    notifyListeners();
  }

  void select(Set<String> files) {
    if (_disposed || running || stale) return;
    selection = Set.of(files);
    result = null;
    notifyListeners();
  }

  Future<void> run(Set<String> files) async {
    if (_disposed || running || stale || files.isEmpty) return;
    final token = SliceCheckCancellation();
    _token = token;
    selection = Set.of(files);
    result = null;
    notifyListeners();
    try {
      if (!await verify()) {
        invalidate();
        return;
      }
      if (_disposed || token.isCancelled) return;
      final checked = await runner.run(
        repositoryPath: repository,
        changedFiles: selection!.toList(),
        cancellation: token,
      );
      if (_disposed || stale) return;
      if (!await verify()) {
        invalidate();
        return;
      }
      if (_disposed || stale) return;
      if (!token.isCancelled || checked.status == SliceCheckStatus.stopped) {
        result = checked;
      }
    } catch (_) {
      if (!_disposed && !stale) {
        result = const SliceCheckResult(
          status: SliceCheckStatus.unavailable,
          summary:
              'Could not complete checks. Review the local SDKs and retry.',
          command: '',
          output: '',
          checkedFiles: [],
        );
      }
    } finally {
      _token = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stale = true;
    stop();
    super.dispose();
  }
}
