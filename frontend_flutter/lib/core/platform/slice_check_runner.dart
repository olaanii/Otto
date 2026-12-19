import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'related_tests.dart';

/// Stops a check command and any subprocesses it started.
///
/// Windows tests such as `go test` and Flutter's shell runner create child
/// processes. Dart's [Process.kill] only terminates the process it launched,
/// which can leave those children running after Otto reports a timeout.
Future<void> killCheckProcessTree(Process process) async {
  if (!Platform.isWindows) {
    process.kill();
    return;
  }

  final systemRoot = Platform.environment['SystemRoot'];
  final taskkill = systemRoot == null
      ? 'taskkill.exe'
      : p.join(systemRoot, 'System32', 'taskkill.exe');
  try {
    final result = await Process.run(
      taskkill,
      ['/PID', '${process.pid}', '/T', '/F'],
      runInShell: false,
    );
    if (result.exitCode != 0) process.kill();
  } on ProcessException {
    // Retain direct-process cancellation if taskkill cannot be started.
    process.kill();
  }
}

enum SliceCheckStatus { passed, failed, unavailable, timedOut, stopped }

/// Allows the session UI to stop a currently running selected-slice check.
class SliceCheckCancellation {
  SliceCheckCancellation({this.onProgress, this.onOutput});
  final void Function(int index, int total, String command)? onProgress;
  final void Function(String detail)? onOutput;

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
    this.fileStatuses = const {},
    this.exitCode,
    this.duration = Duration.zero,
  });

  final SliceCheckStatus status;
  final String summary;
  final String command;
  final String output;
  final List<String> checkedFiles;
  // Files in the same Go package share the command outcome.
  final Map<String, SliceCheckStatus> fileStatuses;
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
        r'^(--- FAIL:|panic:|Expected:|Error:|Actual:|E\s+|FAILED\s+)|\.(go|dart|py):\d+:|No module named pytest|\[E\]$',
        caseSensitive: false);
    final start = lines.indexWhere(marker.hasMatch);
    if (start == -1) return null;
    final excerpt = lines.skip(start).take(3).join('\n');
    return excerpt.length > 450 ? '${excerpt.substring(0, 450)}…' : excerpt;
  }
}

/// Runs selected Flutter, Python and Node tests, and selected Go packages.
///
/// The runner uses fixed commands, never a shell command supplied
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
    final flutterPackages = <String>{};
    final seen = <String>{};
    final root = await Directory(repository).resolveSymbolicLinks();
    // Explicit test selections are exact. Only source-only slices need lookup.
    final explicit = changedFiles.where(isSupportedTest).toList();
    final targets = explicit.isNotEmpty
        ? explicit
        : await discoverRelatedTests(repository, changedFiles);
    for (final relative in targets) {
      final normalized = p.normalize(relative.replaceAll('\\', '/'));
      if (!seen.add(normalized)) continue;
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
      if (!isSupportedTest(normalized)) {
        continue;
      }
      if (!p.isWithin(root, await File(absolute).resolveSymbolicLinks())) {
        return _CheckPlan.error(
            'A selected test resolves outside the repository.');
      }
      if (isNodeTest(normalized)) {
        final source = await File(absolute).readAsString();
        final nodeBuiltin = RegExp(r'''["']node:test["']''').hasMatch(source);
        if (nodeBuiltin && RegExp(r'\.(js|mjs|cjs)$').hasMatch(fileName)) {
          candidates.add(_TestCommand(
            executable: 'node',
            args: ['--test', absolute],
            workingDirectory: repository,
            display: 'node --test ${normalized.replaceAll('\\', '/')}',
            file: normalized,
          ));
        } else if (nodeBuiltin && RegExp(r'\.(ts|tsx)$').hasMatch(fileName)) {
          final packageRoot = _findAncestorWithFile(
              p.dirname(absolute), repository, 'package.json');
          if (packageRoot != null && _declaresBunTest(packageRoot)) {
            final relativeTest = p.relative(absolute, from: packageRoot);
            candidates.add(_TestCommand(
              executable: 'bun',
              args: ['test', absolute],
              workingDirectory: packageRoot,
              display: 'bun test ${relativeTest.replaceAll('\\', '/')}',
              file: normalized,
            ));
          } else {
            return _CheckPlan.error(
                'This TypeScript test uses node:test. Declare a Bun test script in its package.json or provide a supported Jest setup.');
          }
        } else {
          final packageRoot = _findAncestorWithFile(
              p.dirname(absolute), repository, 'package.json');
          final manifest =
              packageRoot == null ? null : _javascriptDependencies(packageRoot);
          if (manifest == null || !manifest.contains('jest')) {
            return _CheckPlan.error(
                'This test needs node:test or a project with Jest declared and installed.');
          }
          if (manifest.contains('vitest')) {
            return _CheckPlan.error(
                'Both Jest and Vitest are declared; Otto cannot determine which runner owns this test.');
          }
          final jest = _findAncestorWithFile(packageRoot!, repository,
              p.join('node_modules', 'jest', 'bin', 'jest.js'));
          if (jest == null) {
            return _CheckPlan.error(
                'Jest is declared but not installed in this project.');
          }
          final entry = p.join(jest, 'node_modules', 'jest', 'bin', 'jest.js');
          final relativeTest = p.relative(absolute, from: packageRoot);
          candidates.add(_TestCommand(
            executable: 'node',
            args: [entry, '--runInBand', '--runTestsByPath', absolute],
            workingDirectory: packageRoot,
            display:
                'jest --runInBand --runTestsByPath ${relativeTest.replaceAll('\\', '/')}',
            file: normalized,
          ));
        }
      } else if (fileName.endsWith('_test.go')) {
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
              '-v',
              packagePath == '.'
                  ? '.'
                  : './${p.posix.joinAll(p.split(packagePath))}'
            ],
            workingDirectory: moduleRoot,
            display:
                'go test -v ${packagePath == '.' ? '.' : './${p.posix.joinAll(p.split(packagePath))}'}',
            file: normalized,
          ));
        }
      } else if (fileName.endsWith('.py')) {
        final venv = p.join(
            repository,
            '.venv',
            Platform.isWindows ? 'Scripts' : 'bin',
            Platform.isWindows ? 'python.exe' : 'python');
        final localPython = File(venv).existsSync();
        candidates.add(_TestCommand(
          executable:
              localPython ? venv : (Platform.isWindows ? 'python' : 'python3'),
          args: ['-m', 'pytest', normalized],
          workingDirectory: repository,
          display:
              '${localPython ? (Platform.isWindows ? ".venv/Scripts/python.exe" : ".venv/bin/python") : "python"} -m pytest ${normalized.replaceAll('\\', '/')}',
          file: normalized,
        ));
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
          // Commands run serially and stop on failure. Only the first test
          // per package needs to resolve dependencies during this run.
          final reuse = !flutterPackages.add(packageRoot);
          candidates.add(_TestCommand(
            executable: 'flutter',
            args: ['test', if (reuse) '--no-pub', testPath],
            workingDirectory: packageRoot,
            display:
                'flutter test ${reuse ? "--no-pub " : ""}${p.posix.joinAll(p.split(testPath))}',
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
        'No matching Go, Flutter, Python or Node tests found for this slice.',
      );
    }

    final files = candidates.map((e) => e.file).toSet().toList(growable: false);
    final requested =
        targets.map((path) => p.normalize(path.replaceAll('\\', '/'))).toSet();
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
    final statuses = <String, SliceCheckStatus>{};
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
          fileStatuses: Map.unmodifiable(statuses),
          duration: watch.elapsed,
        );
      }
      final targets = plan.candidates
          .where((target) => target.key == command.key)
          .map((target) => target.file.replaceAll('\\', '/'))
          .toSet();
      void record(SliceCheckStatus status) {
        for (final file in targets) {
          statuses[file] = status;
        }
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
        files.addAll(targets);
        cancellation?.onProgress
            ?.call(labels.length, plan.commands.length, command.display);
        var pendingStdoutLine = '';
        final stdoutFuture =
            process.stdout.transform(utf8.decoder).map((chunk) {
          if (command.executable == 'go') {
            final lines = '$pendingStdoutLine$chunk'.split('\n');
            pendingStdoutLine = lines.removeLast();
            for (final line in lines) {
              final match =
                  RegExp(r'^=== RUN\s+(.+)$').firstMatch(line.trimRight());
              if (match != null) {
                cancellation?.onOutput?.call('Running ${match[1]}');
              }
            }
          }
          return chunk;
        }).join();
        final stderrFuture = process.stderr.transform(utf8.decoder).join();
        final exitCode = await _waitForProcess(
          process,
          cancellation: cancellation,
        ).timeout(
          timeout,
          onTimeout: () async {
            await killCheckProcessTree(process);
            throw TimeoutException('The selected slice checks timed out.');
          },
        );
        output
          ..write(await stdoutFuture)
          ..write(await stderrFuture);
        record(exitCode == null
            ? SliceCheckStatus.stopped
            : exitCode == 0
                ? SliceCheckStatus.passed
                : SliceCheckStatus.failed);
        if (exitCode == null) {
          watch.stop();
          return SliceCheckResult(
            status: SliceCheckStatus.stopped,
            summary: 'Checks were stopped by the user.',
            command: labels.join(' · '),
            output: output.toString().trim(),
            checkedFiles: files,
            fileStatuses: Map.unmodifiable(statuses),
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
            fileStatuses: Map.unmodifiable(statuses),
            exitCode: exitCode,
            duration: watch.elapsed,
          );
        }
      } on TimeoutException {
        record(SliceCheckStatus.timedOut);
        watch.stop();
        return SliceCheckResult(
          status: SliceCheckStatus.timedOut,
          summary: 'Checks stopped after the five minute limit.',
          command: labels.join(' · '),
          output: output.toString().trim(),
          checkedFiles: files,
          fileStatuses: Map.unmodifiable(statuses),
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
          fileStatuses: Map.unmodifiable(statuses),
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
      fileStatuses: Map.unmodifiable(statuses),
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
      cancellation.whenCancelled.then<int?>((_) async {
        await killCheckProcessTree(process);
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

  Set<String>? _javascriptDependencies(String packageRoot) {
    try {
      final value = jsonDecode(
          File(p.join(packageRoot, 'package.json')).readAsStringSync());
      if (value is! Map<String, dynamic>) return null;
      return [value['dependencies'], value['devDependencies']]
          .whereType<Map<String, dynamic>>()
          .expand((dependencies) => dependencies.keys.whereType<String>())
          .toSet();
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  bool _declaresBunTest(String packageRoot) {
    try {
      final value = jsonDecode(
          File(p.join(packageRoot, 'package.json')).readAsStringSync());
      if (value is! Map<String, dynamic>) return false;
      final scripts = value['scripts'];
      if (scripts is! Map<String, dynamic>) return false;
      final test = scripts['test'];
      return test is String &&
          RegExp(r'(^|[;&|])\s*bun\s+test\b').hasMatch(test);
    } on FormatException {
      return false;
    } on FileSystemException {
      return false;
    }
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
