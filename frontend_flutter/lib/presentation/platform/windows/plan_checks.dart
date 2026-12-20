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
  // Draft evidence belongs to this verified snapshot. Changing the next
  // selection still clears the result used for commit authorization.
  final outcomes = <String, SliceCheckStatus>{};
  final requested = <String>{};
  String? progress;
  bool _receivedOutput = false;
  bool get receivedOutput => _receivedOutput;
  final _elapsed = Stopwatch();
  Duration get elapsed => _elapsed.elapsed;
  Set<String>? selection;
  bool stale = false;
  bool _disposed = false;
  bool get running => _token != null;

  void stop() => _token?.cancel();

  void invalidate() {
    if (_disposed || stale) return;
    stale = true;
    outcomes.clear();
    requested.clear();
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
    progress = null;
    _receivedOutput = false;
    var currentCheck = '';
    final token = SliceCheckCancellation(onProgress: (index, total, command) {
      if (_disposed || stale || !running) return;
      currentCheck = 'Check $index of $total · $command';
      progress = currentCheck;
      notifyListeners();
    }, onOutput: (detail) {
      if (_disposed || stale || !running || currentCheck.isEmpty) return;
      _receivedOutput = true;
      progress = '$currentCheck · $detail';
      notifyListeners();
    });
    _token = token;
    _elapsed
      ..reset()
      ..start();
    selection = Set.of(files);
    result = null;
    notifyListeners();
    try {
      if (!await verify()) {
        invalidate();
        return;
      }
      if (_disposed || token.isCancelled) return;
      for (final file in selection!) {
        requested.add(file.replaceAll('\\', '/'));
        outcomes.remove(file.replaceAll('\\', '/'));
      }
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
        requested.removeAll(
            checked.checkedFiles.map((path) => path.replaceAll('\\', '/')));
        for (final entry in checked.fileStatuses.entries) {
          outcomes[entry.key.replaceAll('\\', '/')] = entry.value;
        }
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
      _elapsed.stop();
      progress = null;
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
