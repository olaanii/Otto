import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

enum SliceCheckStatus { passed, failed, unavailable, timedOut, stopped }

/// Allows the session UI to stop a currently running selected-slice check.
class SliceCheckCancellation {
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

class SliceCheckResult {
  const SliceCheckResult({
    required this.status,
    required this.summary,
    required this.command,
    required this.output,
    required this.checkedFiles,
    this.exitCode,
    this.duration = Duration.zero,
  });

  final SliceCheckStatus status;
  final String summary;
  final String command;
  final String output;
  final List<String> checkedFiles;
  final int? exitCode;
  final Duration duration;

  bool get passed => status == SliceCheckStatus.passed;

  /// Local UI only. Logs may contain private file paths and test data.
  String? get failureExcerpt {
    if (status != SliceCheckStatus.failed) return null;
    final lines = output
        .replaceAll(RegExp(r'\x1B\[[0-9;]*m'), '')
        .split(RegExp(r'[\r\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final marker = RegExp(
        r'^(--- FAIL:|panic:|Expected:|Error:|Actual:)|\.(go|dart):\d+:|\[E\]$',
        caseSensitive: false);
    final start = lines.indexWhere(marker.hasMatch);
    if (start == -1) return null;
    final excerpt = lines.skip(start).take(3).join('\n');
    return excerpt.length > 450 ? '${excerpt.substring(0, 450)}…' : excerpt;
  }
}

/// Runs only selected Flutter tests and the Go packages containing selected tests.
///
/// The runner uses fixed Flutter/Go commands, never a shell command supplied
/// by the repository or model. It does not fall back to running the whole repo.
class SliceCheckRunner {
  const SliceCheckRunner({this.timeout = const Duration(minutes: 5)});

  final Duration timeout;

  Future<List<String>> preview(
      String repositoryPath, List<String> files) async {
    final plan = await _resolve(repositoryPath, files);
    if (plan.error != null) return [plan.error!];
    return [
      for (final command in plan.commands)
        '${p.relative(command.workingDirectory, from: p.absolute(repositoryPath))}  ·  ${command.display}'
            '${command.executable == "go" ? "  (whole package)" : ""}',
    ];
  }

  Future<_CheckPlan> _resolve(
      String repositoryPath, List<String> changedFiles) async {
    final repository = p.normalize(p.absolute(repositoryPath));
    if (!Directory(repository).existsSync()) {
      return _CheckPlan.error('The repository path is unavailable.');
    }

    final candidates = <_TestCommand>[];
    final root = await Directory(repository).resolveSymbolicLinks();
    for (final relative in changedFiles) {
      final normalized = p.normalize(relative.replaceAll('\\', '/'));
      if (p.isAbsolute(normalized) ||
          normalized == '..' ||
          normalized.startsWith('../') ||
          normalized.contains('/../')) {
        continue;
      }
      final absolute = p.normalize(p.join(repository, normalized));
      if (!p.isWithin(repository, absolute) || !File(absolute).existsSync()) {
        continue;
      }
      final fileName = p.basename(normalized);
      if (!fileName.endsWith('_test.go') && !fileName.endsWith('_test.dart')) {
        continue;
      }
      if (!p.isWithin(root, await File(absolute).resolveSymbolicLinks())) {
        return _CheckPlan.error(
            'A selected test resolves outside the repository.');
      }
      if (fileName.endsWith('_test.go')) {
        final moduleRoot = _findAncestorWithFile(
          p.dirname(absolute),
          repository,
          'go.mod',
        );
        if (moduleRoot != null) {
          final packagePath = p.relative(p.dirname(absolute), from: moduleRoot);
          candidates.add(_TestCommand(
            executable: 'go',
            args: [
              'test',
              packagePath == '.'
                  ? '.'
                  : './${p.posix.joinAll(p.split(packagePath))}'
            ],
            workingDirectory: moduleRoot,
            display:
                'go test ${packagePath == '.' ? '.' : './${p.posix.joinAll(p.split(packagePath))}'}',
            file: normalized,
          ));
        }
      } else if (fileName.endsWith('_test.dart')) {
        final packageRoot = _findAncestorWithFile(
          p.dirname(absolute),
          repository,
          'pubspec.yaml',
        );
        if (packageRoot != null) {
          final testPath = p.relative(absolute, from: packageRoot);
          if (Platform.isWindows &&
              !RegExp(r'^[\w./\\ -]+$').hasMatch(testPath)) {
            continue;
          }
          candidates.add(_TestCommand(
            executable: 'flutter',
            args: ['test', testPath],
            workingDirectory: packageRoot,
            display: 'flutter test ${p.posix.joinAll(p.split(testPath))}',
            file: normalized,
            useShell: Platform.isWindows,
          ));
        }
      }
    }

    final commands = <String, _TestCommand>{};
    for (final command in candidates) {
      commands.putIfAbsent(command.key, () => command);
    }
    if (commands.isEmpty) {
      return _CheckPlan.error(
        'This slice does not include a supported Go or Flutter test file.',
      );
    }

    final files = candidates.map((e) => e.file).toSet().toList(growable: false);
    final requested = changedFiles
        .where(
            (path) => path.endsWith('_test.go') || path.endsWith('_test.dart'))
        .map((path) => p.normalize(path.replaceAll('\\', '/')))
        .toSet();
    if (!files.toSet().containsAll(requested)) {
      return _CheckPlan.error(
          'Some selected tests are missing or unsupported. Review the test selection.');
    }
    return _CheckPlan(commands.values.toList(), candidates);
  }

  Future<SliceCheckResult> run({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) async {
    final plan = await _resolve(repositoryPath, changedFiles);
    if (plan.error != null) return _unavailable(plan.error!);
    final labels = <String>[];
    final files = <String>[];
    final watch = Stopwatch()..start();
    final output = StringBuffer();
    for (final command in plan.commands) {
      if (cancellation?.isCancelled ?? false) {
        watch.stop();
        return SliceCheckResult(
          status: SliceCheckStatus.stopped,
          summary: 'Checks stopped before the next test target started.',
          command: labels.join(' · '),
          output: output.toString().trim(),
          checkedFiles: files,
          duration: watch.elapsed,
        );
      }
      output.writeln('\$ ${command.display}');
      try {
        final process = await Process.start(
          command.executable,
          command.args,
          workingDirectory: command.workingDirectory,
          runInShell: command.useShell,
          mode: ProcessStartMode.normal,
        );
        labels.add(command.display);
        files.addAll(plan.candidates
            .where((target) => target.key == command.key)
            .map((target) => target.file.replaceAll('\\', '/'))
            .toSet());
        final stdoutFuture = process.stdout.transform(utf8.decoder).join();
        final stderrFuture = process.stderr.transform(utf8.decoder).join();
        final exitCode = await _waitForProcess(
          process,
          cancellation: cancellation,
        ).timeout(
          timeout,
          onTimeout: () {
            process.kill();
            throw TimeoutException('The selected slice checks timed out.');
          },
        );
        output
          ..write(await stdoutFuture)
          ..write(await stderrFuture);
        if (exitCode == null) {
          watch.stop();
          return SliceCheckResult(
            status: SliceCheckStatus.stopped,
            summary: 'Checks were stopped by the user.',
            command: labels.join(' · '),
            output: output.toString().trim(),
            checkedFiles: files,
            duration: watch.elapsed,
          );
        }
        if (exitCode != 0) {
          watch.stop();
          return SliceCheckResult(
            status: SliceCheckStatus.failed,
            summary: 'Checks failed with exit code $exitCode.',
            command: labels.join(' · '),
            output: output.toString().trim(),
            checkedFiles: files,
            exitCode: exitCode,
            duration: watch.elapsed,
          );
        }
      } on TimeoutException {
        watch.stop();
        return SliceCheckResult(
          status: SliceCheckStatus.timedOut,
          summary: 'Checks stopped after the five minute limit.',
          command: labels.join(' · '),
          output: output.toString().trim(),
          checkedFiles: files,
          duration: watch.elapsed,
        );
      } on ProcessException catch (error) {
        watch.stop();
        return SliceCheckResult(
          status: SliceCheckStatus.unavailable,
          summary: 'Could not start ${command.executable}: ${error.message}',
          command: labels.join(' · '),
          output: output.toString().trim(),
          checkedFiles: files,
          duration: watch.elapsed,
        );
      }
    }
    watch.stop();
    return SliceCheckResult(
      status: SliceCheckStatus.passed,
      summary: 'All selected test targets passed.',
      command: labels.join(' · '),
      output: output.toString().trim(),
      checkedFiles: files,
      exitCode: 0,
      duration: watch.elapsed,
    );
  }

  Future<int?> _waitForProcess(
    Process process, {
    required SliceCheckCancellation? cancellation,
  }) {
    if (cancellation == null) return process.exitCode.then((value) => value);
    return Future.any<int?>([
      process.exitCode.then<int?>((value) => value),
      cancellation.whenCancelled.then<int?>((_) {
        process.kill();
        return null;
      }),
    ]);
  }

  String? _findAncestorWithFile(String start, String stopAt, String fileName) {
    var current = start;
    while (p.isWithin(stopAt, current) || current == stopAt) {
      if (File(p.join(current, fileName)).existsSync()) return current;
      if (current == stopAt) break;
      final parent = p.dirname(current);
      if (parent == current ||
          !p.isWithin(stopAt, parent) && parent != stopAt) {
        break;
      }
      current = parent;
    }
    return null;
  }

  SliceCheckResult _unavailable(String summary) => SliceCheckResult(
        status: SliceCheckStatus.unavailable,
        summary: summary,
        command: '',
        output: '',
        checkedFiles: const [],
      );
}

class _CheckPlan {
  _CheckPlan(this.commands, this.candidates) : error = null;
  _CheckPlan.error(this.error)
      : commands = const [],
        candidates = const [];
  final List<_TestCommand> commands;
  final List<_TestCommand> candidates;
  final String? error;
}

class _TestCommand {
  const _TestCommand({
    required this.executable,
    required this.args,
    required this.workingDirectory,
    required this.display,
    required this.file,
    this.useShell = false,
  });

  final String executable;
  final List<String> args;
  final String workingDirectory;
  final String display;
  final String file;
  final bool useShell;

  String get key => '$executable|$workingDirectory|${args.join('|')}';
}
