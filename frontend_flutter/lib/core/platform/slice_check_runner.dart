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

/// Retains a useful tail of test output without letting noisy suites exhaust
/// Otto's memory. Streams are still drained after truncation so child processes
/// cannot block while writing to a full pipe.
class _TailOutput {
  _TailOutput(this.maxCharacters);

  final int maxCharacters;
  String _value = '';
  bool _truncated = false;

  void write(String chunk) {
    if (chunk.isEmpty) return;
    final combined = '$_value$chunk';
    if (combined.length > maxCharacters) {
      _value = combined.substring(combined.length - maxCharacters);
      _truncated = true;
    } else {
      _value = combined;
    }
  }

  void writeln(String line) => write('$line\n');

  @override
  String toString() =>
      _truncated ? '[Earlier output omitted]\n$_value' : _value;
}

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
        r'^(--- FAIL:|panic:|Expected:|Error:|AssertionError\b|Actual:|E\s+|FAILED\s+)|\.(go|dart|py):\d+:|No module named pytest|\[E\]$',
        caseSensitive: false);
    final start = lines.indexWhere(marker.hasMatch);
    if (start == -1) return null;
    final excerpt = lines.skip(start).take(3).join('\n');
    return excerpt.length > 450 ? '${excerpt.substring(0, 450)}…' : excerpt;
  }
}

/// Runs selected Flutter, Python and Node test files and selected Go packages.
///
/// The runner uses fixed commands, never a shell command supplied
/// by the repository or model. It does not fall back to running the whole repo.
class SliceCheckRunner {
  const SliceCheckRunner({
    this.timeout = const Duration(minutes: 5),
    this.goPackageTimeout = const Duration(minutes: 15),
  });

  final Duration timeout;
  final Duration goPackageTimeout;

  Future<List<String>> preview(
      String repositoryPath, List<String> files) async {
    final plan = await _resolve(repositoryPath, files);
    if (plan.error != null) return [plan.error!];
    return [
      for (final command in plan.commands)
        '${p.relative(command.workingDirectory, from: p.absolute(repositoryPath))}  ·  ${command.display}'
            '${command.goRunAll ? "  (TestMain requires the whole package)" : command.executable == "go" ? "  (package compiles; only matching tests run)" : ""}',
      for (final entry in plan.unavailable.entries)
        '${entry.key}  ·  Not run: ${entry.value}',
    ];
  }

  Future<_CheckPlan> _resolve(
      String repositoryPath, List<String> changedFiles) async {
    final repository = p.normalize(p.absolute(repositoryPath));
    if (!Directory(repository).existsSync()) {
      return _CheckPlan.error('The repository path is unavailable.');
    }

    final candidates = <_TestCommand>[];
    final goPackages = <String, _GoCheckPackage>{};
    final flutterPackages = <String>{};
    final seen = <String>{};
    final unavailable = <String, String>{};
    final root = await Directory(repository).resolveSymbolicLinks();
    // Explicit test selections are exact. Only source-only slices need lookup.
    final explicit = changedFiles.where(isSupportedTest).toList();
    final targets = explicit.isNotEmpty
        ? explicit
        : await discoverRelatedTests(repository, changedFiles);
    for (final relative in targets) {
      final normalized =
          p.normalize(relative.replaceAll('\\', '/')).replaceAll('\\', '/');
      if (!seen.add(normalized)) continue;
      if (p.isAbsolute(normalized) ||
          normalized == '..' ||
          normalized.startsWith('../') ||
          normalized.contains('/../')) {
        unavailable[normalized] =
            'The selected path is outside the repository.';
        continue;
      }
      final absolute = p.normalize(p.join(repository, normalized));
      if (!p.isWithin(repository, absolute)) {
        unavailable[normalized] =
            'The selected path is outside the repository.';
        continue;
      }
      if (!File(absolute).existsSync()) {
        unavailable[normalized] = 'The selected test file is missing.';
        continue;
      }
      final fileName = p.basename(normalized);
      if (!isSupportedTest(normalized)) {
        continue;
      }
      if (!p.isWithin(root, await File(absolute).resolveSymbolicLinks())) {
        unavailable[normalized] =
            'The selected test resolves outside the repository.';
        continue;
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
            unavailable[normalized] =
                'This TypeScript test uses node:test. Declare a Bun test script in its package.json or provide a supported Jest setup.';
          }
        } else {
          final packageRoot = _findAncestorWithFile(
              p.dirname(absolute), repository, 'package.json');
          final manifest =
              packageRoot == null ? null : _javascriptDependencies(packageRoot);
          if (manifest == null || !manifest.contains('jest')) {
            unavailable[normalized] =
                'This test needs node:test or a project with Jest declared and installed.';
          } else if (manifest.contains('vitest')) {
            unavailable[normalized] =
                'Both Jest and Vitest are declared; Otto cannot determine which runner owns this test.';
          } else {
            final jest = _findAncestorWithFile(packageRoot!, repository,
                p.join('node_modules', 'jest', 'bin', 'jest.js'));
            if (jest == null) {
              unavailable[normalized] =
                  'Jest is declared but not installed in this project.';
            } else {
              final entry =
                  p.join(jest, 'node_modules', 'jest', 'bin', 'jest.js');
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
          }
        }
      } else if (fileName.endsWith('_test.go')) {
        final source = await File(absolute).readAsString();
        final testNames = _goTestNames(source);
        final hasTestMain = _hasGoTestMain(source);
        if (testNames.isEmpty && !hasTestMain) {
          unavailable[normalized] =
              'No top-level Test or Example functions were found in this Go test file.';
          continue;
        }
        final moduleRoot = _findAncestorWithFile(
          p.dirname(absolute),
          repository,
          'go.mod',
        );
        if (moduleRoot != null) {
          final packagePath = p.relative(p.dirname(absolute), from: moduleRoot);
          final package = goPackages.putIfAbsent(
            '$moduleRoot|$packagePath',
            () => _GoCheckPackage(
                moduleRoot: moduleRoot, packagePath: packagePath),
          );
          package.files.add(normalized);
          package.testNames.addAll(testNames);
          package.runAll = package.runAll || hasTestMain;
        } else {
          unavailable[normalized] = 'No go.mod was found for this Go test.';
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
            unavailable[normalized] =
                'This test path contains characters unsupported by the Windows runner.';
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
        } else {
          unavailable[normalized] =
              'No pubspec.yaml was found for this Flutter test.';
        }
      }
    }

    for (final package in goPackages.values) {
      final packagePath = package.packagePath == '.'
          ? '.'
          : './${p.posix.joinAll(p.split(package.packagePath))}';
      final names = package.testNames.toList()..sort();
      final pattern = r'^(' + names.map(RegExp.escape).join('|') + r')$';
      final args = package.runAll
          ? ['test', '-v', packagePath]
          : ['test', '-v', '-run', pattern, packagePath];
      final display = package.runAll
          ? 'go test -v $packagePath'
          : "go test -v -run '$pattern' $packagePath";
      for (final file in package.files) {
        candidates.add(_TestCommand(
          executable: 'go',
          args: args,
          workingDirectory: package.moduleRoot,
          display: display,
          file: file,
          goRunAll: package.runAll,
        ));
      }
    }

    final files = candidates.map((e) => e.file).toSet().toList(growable: false);
    final requested = targets
        .map((path) =>
            p.normalize(path.replaceAll('\\', '/')).replaceAll('\\', '/'))
        .toSet();
    final resolved = {...files.toSet(), ...unavailable.keys};
    if (!resolved.containsAll(requested)) {
      final missing = requested.difference(resolved).toList()..sort();
      return _CheckPlan.error(
          'Some selected tests are missing or unsupported: ${missing.join(', ')}. Review the test selection.');
    }
    final commands = <String, _TestCommand>{};
    for (final command in candidates) {
      commands.putIfAbsent(command.key, () => command);
    }
    if (commands.isEmpty) {
      if (unavailable.isNotEmpty) {
        return _CheckPlan(const [], const [], unavailable: unavailable);
      }
      return _CheckPlan.error(
        'No matching Go, Flutter, Python or Node tests found for this slice.',
      );
    }

    final uniqueCommands = commands.values.toList();
    // Go package commands are resolved after the other targets so they can
    // combine tests from the same package. Keep the preview and execution
    // order deterministic by placing those grouped commands first.
    final orderedCommands = [
      ...uniqueCommands.where((command) => command.executable == 'go'),
      ...uniqueCommands.where((command) => command.executable != 'go'),
    ];
    return _CheckPlan(orderedCommands, candidates, unavailable: unavailable);
  }

  Set<String> _goTestNames(String source) => RegExp(
        r'^func\s+((?:Test|Example)[A-Za-z0-9_]*)\s*\(',
        multiLine: true,
      )
          .allMatches(source)
          .map((match) => match[1]!)
          .where((name) => name != 'TestMain')
          .toSet();

  bool _hasGoTestMain(String source) =>
      RegExp(r'^func\s+TestMain\s*\(', multiLine: true).hasMatch(source);

  Future<SliceCheckResult> run({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled ?? false) {
      return const SliceCheckResult(
        status: SliceCheckStatus.stopped,
        summary: 'Checks stopped before the next test target started.',
        command: '',
        output: '',
        checkedFiles: [],
      );
    }
    final plan = await _resolve(repositoryPath, changedFiles);
    if (plan.error != null) return _unavailable(plan.error!);
    if (plan.commands.isEmpty) {
      return SliceCheckResult(
        status: SliceCheckStatus.unavailable,
        summary: _unavailableSummary(plan.unavailable),
        command: '',
        output: '',
        checkedFiles: const [],
        fileStatuses: Map.unmodifiable({
          for (final file in plan.unavailable.keys)
            file: SliceCheckStatus.unavailable,
        }),
      );
    }
    final labels = <String>[];
    final files = <String>[];
    final statuses = <String, SliceCheckStatus>{
      for (final file in plan.unavailable.keys)
        file: SliceCheckStatus.unavailable,
    };
    final unavailable = Map<String, String>.of(plan.unavailable);
    final watch = Stopwatch()..start();
    final output = _TailOutput(512 * 1024);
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
        final stdoutOutput = _TailOutput(256 * 1024);
        final stderrOutput = _TailOutput(256 * 1024);
        var pendingStdoutLine = '';
        final stdoutFuture = process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen((chunk) {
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
          stdoutOutput.write(chunk);
        }).asFuture<void>();
        final stderrFuture = process.stderr
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen(stderrOutput.write)
            .asFuture<void>();
        final exitCode = await _waitForProcess(
          process,
          cancellation: cancellation,
        ).timeout(
          command.executable == 'go' ? goPackageTimeout : timeout,
          onTimeout: () async {
            await killCheckProcessTree(process);
            await Future.wait([stdoutFuture, stderrFuture]);
            output
              ..write(stdoutOutput.toString())
              ..write(stderrOutput.toString());
            throw TimeoutException('The selected slice checks timed out.');
          },
        );
        output
          ..write(stdoutOutput.toString())
          ..write(stderrOutput.toString());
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
          summary: command.executable == 'go'
              ? 'Go package checks stopped after the fifteen minute limit.'
              : 'Checks stopped after the five minute limit.',
          command: labels.join(' · '),
          output: output.toString().trim(),
          checkedFiles: files,
          fileStatuses: Map.unmodifiable(statuses),
          duration: watch.elapsed,
        );
      } on ProcessException catch (error) {
        for (final file in targets) {
          statuses[file] = SliceCheckStatus.unavailable;
          unavailable[file] =
              'Could not start ${command.executable}: ${error.message}';
        }
      }
    }
    watch.stop();
    final passedCount = statuses.values
        .where((status) => status == SliceCheckStatus.passed)
        .length;
    final hasUnavailable = unavailable.isNotEmpty;
    return SliceCheckResult(
      status: hasUnavailable
          ? SliceCheckStatus.unavailable
          : SliceCheckStatus.passed,
      summary: hasUnavailable
          ? _unavailableSummary(unavailable, passedCount: passedCount)
          : 'All selected test targets passed.',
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

  String _unavailableSummary(Map<String, String> unavailable,
      {int passedCount = 0}) {
    final details = unavailable.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join(' · ');
    final prefix = passedCount == 0
        ? 'Selected checks could not run.'
        : '$passedCount selected ${passedCount == 1 ? 'test passed' : 'tests passed'}; ${unavailable.length} ${unavailable.length == 1 ? 'check was' : 'checks were'} not run.';
    return details.isEmpty ? prefix : '$prefix $details';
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
  _CheckPlan(this.commands, this.candidates, {this.unavailable = const {}})
      : error = null;
  _CheckPlan.error(this.error)
      : commands = const [],
        candidates = const [],
        unavailable = const {};
  final List<_TestCommand> commands;
  final List<_TestCommand> candidates;
  final Map<String, String> unavailable;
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
    this.goRunAll = false,
  });

  final String executable;
  final List<String> args;
  final String workingDirectory;
  final String display;
  final String file;
  final bool useShell;
  final bool goRunAll;

  String get key => '$executable|$workingDirectory|${args.join('|')}';
}

class _GoCheckPackage {
  _GoCheckPackage({required this.moduleRoot, required this.packagePath});

  final String moduleRoot;
  final String packagePath;
  final Set<String> testNames = {};
  final List<String> files = [];
  bool runAll = false;
}
