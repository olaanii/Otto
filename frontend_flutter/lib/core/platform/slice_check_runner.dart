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
}

/// Runs only test files explicitly included in the selected slice.
///
/// The runner uses fixed Flutter/Go commands, never a shell command supplied
/// by the repository or model. It does not fall back to running the whole repo.
class SliceCheckRunner {
  const SliceCheckRunner({this.timeout = const Duration(minutes: 5)});

  final Duration timeout;

  Future<SliceCheckResult> run({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) async {
    final repository = p.normalize(p.absolute(repositoryPath));
    if (!Directory(repository).existsSync()) {
      return _unavailable('The repository path is unavailable.');
    }

    final candidates = <_TestCommand>[];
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
      return _unavailable(
        'This slice does not include a supported Go or Flutter test file.',
      );
    }

    final files = commands.values.map((e) => e.file).toList(growable: false);
    final labels =
        commands.values.map((e) => e.display).toList(growable: false);
    final watch = Stopwatch()..start();
    final output = StringBuffer();
    for (final command in commands.values) {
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
