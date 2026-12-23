import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/core/platform/related_tests.dart';

Future<void> writeGoTest(
    Directory repository, String path, String testName) async {
  final file = File('${repository.path}/$path');
  await file.parent.create(recursive: true);
  await file.writeAsString('''
package selected_test
import "testing"
func $testName(t *testing.T) {}
''');
}

void main() {
  test('stops child processes with a Windows check process', () async {
    if (!Platform.isWindows) return;

    final systemRoot = Platform.environment['SystemRoot'];
    final powershell = systemRoot == null
        ? 'powershell.exe'
        : [
            systemRoot,
            'System32',
            'WindowsPowerShell',
            'v1.0',
            'powershell.exe'
          ].join(Platform.pathSeparator);
    final temp = await Directory.systemTemp.createTemp('otto-check-tree-');
    final pidFile = File('${temp.path}${Platform.pathSeparator}child.pid');
    final quotedPidPath = pidFile.path.replaceAll("'", "''");
    final script = '''
\$child = Start-Process -FilePath (Join-Path \$PSHOME 'powershell.exe') -WindowStyle Hidden -ArgumentList @('-NoLogo', '-NoProfile', '-Command', 'Start-Sleep -Seconds 60') -PassThru
[IO.File]::WriteAllText('$quotedPidPath', \$child.Id.ToString())
Start-Sleep -Seconds 60
''';
    final parent = await Process.start(
      powershell,
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script],
    );

    try {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (!await pidFile.exists() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(await pidFile.exists(), isTrue,
          reason: 'The test child must be running before termination.');
      final childPid = int.parse(await pidFile.readAsString());

      await killCheckProcessTree(parent);

      final check = await Process.run(
        powershell,
        [
          '-NoLogo',
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          'if (Get-Process -Id $childPid -ErrorAction SilentlyContinue) { exit 1 }',
        ],
      );
      expect(check.exitCode, 0,
          reason: 'The test child should not survive process-tree cleanup.');
    } finally {
      await killCheckProcessTree(parent);
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }, skip: !Platform.isWindows);

  test('shows pytest assertion and missing dependency details', () {
    SliceCheckResult failure(String output) => SliceCheckResult(
        status: SliceCheckStatus.failed,
        summary: 'exit 1',
        command: 'python -m pytest',
        checkedFiles: const ['test_math.py'],
        output: output);
    expect(
        failure('collected 1 item\ntest_math.py F\nE   assert 1 == 2\ntest_math.py:3: AssertionError')
            .failureExcerpt,
        'E   assert 1 == 2\ntest_math.py:3: AssertionError');
    expect(failure('python: No module named pytest').failureExcerpt,
        'python: No module named pytest');
  });

  test('flags known unsupported languages for manual check reporting', () {
    expect(manualCheckLanguage('src/auth/session.rs'), 'Rust');
    expect(manualCheckLanguage('client/Main.kt'), 'Kotlin');
    expect(manualCheckLanguage('frontend/lib/main.dart'), isNull);
    expect(manualCheckLanguage('README.md'), isNull);
  });

  test('failure excerpt strips terminal colors and skips progress output', () {
    const result = SliceCheckResult(
      status: SliceCheckStatus.failed,
      summary: 'exit 1',
      command: 'go test -v .',
      checkedFiles: ['parser_test.go'],
      output:
          'loading\n\x1B[31m--- FAIL: TestParser\x1B[0m\nparser_test.go:14: expected true\nFAIL\nmore output',
    );
    expect(result.failureExcerpt,
        '--- FAIL: TestParser\nparser_test.go:14: expected true\nFAIL');
  });

  group('SliceCheckRunner', () {
    late Directory repository;

    setUp(() async {
      repository = await Directory.systemTemp.createTemp('otto-slice-check-');
    });

    tearDown(() async {
      if (await repository.exists()) await repository.delete(recursive: true);
    });

    test('does not run a broad suite when the slice has no test file',
        () async {
      await File('${repository.path}${Platform.pathSeparator}feature.go')
          .writeAsString('package feature');
      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['feature.go'],
      );

      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.checkedFiles, isEmpty);
      expect(result.output, isEmpty);
    });

    test('reports per-file unavailable status when no selected test can run',
        () async {
      final testFile = File('${repository.path}/test/legacy.test.js');
      await testFile.create(recursive: true);
      await testFile
          .writeAsString("test('legacy runner', () => expect(true));\n");

      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['test/legacy.test.js'],
      );

      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.fileStatuses, {
        'test/legacy.test.js': SliceCheckStatus.unavailable,
      });
      expect(result.summary, contains('test/legacy.test.js'));
    });

    test('finds existing related tests in nested packages without a tree scan',
        () async {
      for (final path in [
        'app/test/presentation/editor_test.dart',
        'app/test/widget/launcher_test.dart',
        'api/user_test.go'
      ]) {
        await File('${repository.path}/$path').create(recursive: true);
      }
      expect(
          relatedTests(repository.path, [
            'app/lib/presentation/windows/editor.dart',
            'api/user.go',
            'app/lib/presentation/editor.dart',
            'api/missing.go',
            'app/lib/presentation/windows/launcher.dart',
          ]),
          [
            'api/user_test.go',
            'app/test/presentation/editor_test.dart',
            'app/test/widget/launcher_test.dart'
          ]);
      expect(testCandidates('../api/user.go'), isEmpty);
      expect(testCandidates(r'C:\outside\user.go'), isEmpty);
    });

    test(
        'source-only slices resolve related checks without extending explicit selections',
        () async {
      for (final path in [
        'ui/pubspec.yaml',
        'ui/test/widget/editor_test.dart',
        'ui/test/other_test.dart',
        'api/go.mod',
      ]) {
        await File('${repository.path}/$path').create(recursive: true);
      }
      await writeGoTest(repository, 'api/pkg/user_test.go', 'TestUser');
      const runner = SliceCheckRunner();
      const sources = ['ui/lib/presentation/editor.dart', 'api/pkg/user.go'];
      expect(await runner.preview(repository.path, sources), [
        r"api  ·  go test -v -run '^(TestUser)$' ./pkg  (package compiles; only matching tests run)",
        'ui  ·  flutter test test/widget/editor_test.dart',
      ]);
      expect(
          await runner.preview(
              repository.path, [...sources, 'ui/test/other_test.dart']),
          ['ui  ·  flutter test test/other_test.dart']);
    });

    test('Go source finds a suite in its package without a matching basename',
        () async {
      for (final path in [
        'go.mod',
        'api/z_test.go',
        'api/_ignored_test.go',
        'api/nested/other_test.go'
      ]) {
        await File('${repository.path}/$path').create(recursive: true);
      }
      await File('${repository.path}/api/helper_test.go')
          .writeAsString('package api\nfunc helper() {}\n');
      await writeGoTest(repository, 'api/z_test.go', 'TestZ');
      await writeGoTest(repository, 'root_test.go', 'TestRoot');
      await writeGoTest(repository, 'api/contracts_test.go', 'TestContracts');
      const sources = ['api/user.go', 'api/parser.go', 'main.go'];
      expect(relatedTests(repository.path, sources),
          ['api/contracts_test.go', 'api/z_test.go', 'root_test.go']);
      expect(
          matchingTargets([
            'api/user.go'
          ], [
            'api/contracts_test.go',
            'api/nested/other_test.go',
            'root_test.go'
          ]),
          {'api/contracts_test.go'});
      expect(relatedTests(repository.path, ['../api/user.go']), isEmpty);
      expect(await const SliceCheckRunner().preview(repository.path, sources), [
        r".  ·  go test -v -run '^(TestContracts|TestZ)$' ./api  (package compiles; only matching tests run)",
        r".  ·  go test -v -run '^(TestRoot)$' .  (package compiles; only matching tests run)"
      ]);
    });

    test('finds Python tests and previews pytest for selected files', () async {
      await File('${repository.path}/tests/test_parser.py')
          .create(recursive: true);
      expect(relatedTests(repository.path, ['src/parser.py']),
          ['tests/test_parser.py']);
      expect(
          await const SliceCheckRunner()
              .preview(repository.path, ['src/parser.py']),
          ['.  ·  python -m pytest tests/test_parser.py']);
    });

    test('matches nested Python tests without selecting unrelated basenames',
        () async {
      for (final path in [
        'tests/search/test_parser.py',
        'tests/payments/parser_test.py',
        'tests/test_parser.py',
      ]) {
        await File('${repository.path}/$path').create(recursive: true);
      }
      const sources = ['src/search/parser.py', 'payments/parser.py'];
      const expected = [
        'tests/payments/parser_test.py',
        'tests/search/test_parser.py',
      ];
      expect(relatedTests(repository.path, sources), expected);
      expect(matchingTargets(sources, [...expected, 'tests/test_parser.py']),
          expected.toSet());
      expect(await const SliceCheckRunner().preview(repository.path, sources), [
        '.  ·  python -m pytest tests/payments/parser_test.py',
        '.  ·  python -m pytest tests/search/test_parser.py',
      ]);
    });

    test('prefers the repository virtual environment for Python checks',
        () async {
      await File('${repository.path}/tests/test_parser.py')
          .create(recursive: true);
      final interpreter =
          Platform.isWindows ? '.venv/Scripts/python.exe' : '.venv/bin/python';
      await File('${repository.path}/$interpreter').create(recursive: true);
      expect(
          await const SliceCheckRunner()
              .preview(repository.path, ['tests/test_parser.py']),
          ['.  ·  $interpreter -m pytest tests/test_parser.py']);
    });

    test('finds and runs a related Node built-in test', () async {
      final testFile = File('${repository.path}/tests/search/parser.test.js');
      await testFile.create(recursive: true);
      await testFile.writeAsString("import test from 'node:test';\n"
          "import assert from 'node:assert/strict';\n"
          "test('works', () => assert.equal(2 + 2, 4));\n");
      await File('${repository.path}/package.json')
          .writeAsString('{"type":"module"}');
      const source = ['src/search/parser.js'];
      expect(relatedTests(repository.path, source),
          ['tests/search/parser.test.js']);
      const runner = SliceCheckRunner();
      expect(await runner.preview(repository.path, source),
          ['.  ·  node --test tests/search/parser.test.js']);
      final result = await runner.run(
          repositoryPath: repository.path, changedFiles: source);
      expect(result.status, SliceCheckStatus.passed, reason: result.output);
      expect(result.checkedFiles, ['tests/search/parser.test.js']);
    });

    test('bounds noisy test output while preserving the failure tail',
        () async {
      final testFile = File('${repository.path}/tests/noisy.test.js');
      await testFile.create(recursive: true);
      await testFile.writeAsString('''
import test from 'node:test';
import assert from 'node:assert/strict';
test('noisy failure', () => {
  process.stdout.write('x'.repeat(700000));
  assert.equal(1, 2, 'noisy test tail mismatch');
});
''');
      await File('${repository.path}/package.json')
          .writeAsString('{"type":"module"}');

      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['tests/noisy.test.js'],
      );

      expect(result.status, SliceCheckStatus.failed, reason: result.output);
      expect(result.output, contains('[Earlier output omitted]'));
      expect(result.output.length, lessThan(530 * 1024));
      expect(result.failureExcerpt, isNotNull);
      expect(result.failureExcerpt, contains('noisy test tail mismatch'));
    });

    test('uses a declared Bun test script for TypeScript node:test files',
        () async {
      final testFile = File('${repository.path}/tests/search/parser.test.ts');
      await testFile.create(recursive: true);
      await testFile.writeAsString("import test from 'node:test';\n"
          "test('works', () => {});\n");
      await File('${repository.path}/package.json').writeAsString(
          '{"scripts":{"test":"bun test tests/search/parser.test.ts"}}');

      expect(
          await const SliceCheckRunner()
              .preview(repository.path, ['src/search/parser.ts']),
          ['.  ·  bun test tests/search/parser.test.ts']);
    });

    test('does not guess how to run other JavaScript frameworks', () async {
      final file = File('${repository.path}/parser.test.js');
      await file.writeAsString("test('jest', () => expect(true).toBe(true));");
      final result = await const SliceCheckRunner().run(
          repositoryPath: repository.path, changedFiles: ['parser.test.js']);
      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.summary, contains('node:test'));
    });

    test(
        'runs supported tests beside unsupported ones without claiming full pass',
        () async {
      final supported = File('${repository.path}/test/search/parser.test.mjs');
      await supported.create(recursive: true);
      await supported.writeAsString("import test from 'node:test';\n"
          "import assert from 'node:assert/strict';\n"
          "test('works', () => assert.equal(2 + 2, 4));\n");
      final unsupported = File('${repository.path}/test/legacy.test.js');
      await unsupported.create(recursive: true);
      await unsupported.writeAsString(
          "test('legacy runner', () => expect(true).toBe(true));\n");

      const runner = SliceCheckRunner();
      final preview = await runner.preview(repository.path,
          ['test/search/parser.test.mjs', 'test/legacy.test.js']);
      expect(preview, hasLength(2));
      expect(preview.first, contains('node --test'));
      expect(preview.last, contains('test/legacy.test.js  ·  Not run:'));

      final result = await runner.run(
        repositoryPath: repository.path,
        changedFiles: const [
          'test/search/parser.test.mjs',
          'test/legacy.test.js',
        ],
      );

      expect(result.status, SliceCheckStatus.unavailable,
          reason: result.output);
      expect(result.checkedFiles, ['test/search/parser.test.mjs']);
      expect(result.fileStatuses, {
        'test/search/parser.test.mjs': SliceCheckStatus.passed,
        'test/legacy.test.js': SliceCheckStatus.unavailable,
      });
      expect(result.summary, contains('1 selected test passed'));
      expect(result.summary, contains('test/legacy.test.js'));
    });

    test('resolves a selected TypeScript Jest test to its exact path',
        () async {
      final testFile = File('${repository.path}/tests/search/parser.test.ts');
      await testFile.create(recursive: true);
      await testFile.writeAsString("test('parser', () => {});");
      await File('${repository.path}/package.json')
          .writeAsString('{"devDependencies":{"jest":"29"}}');
      await File('${repository.path}/node_modules/jest/bin/jest.js')
          .create(recursive: true);
      const source = ['src/search/parser.ts'];
      expect(relatedTests(repository.path, source),
          ['tests/search/parser.test.ts']);
      expect(await const SliceCheckRunner().preview(repository.path, source), [
        '.  ·  jest --runInBand --runTestsByPath tests/search/parser.test.ts'
      ]);
    });

    test('does not guess between Jest and Vitest', () async {
      await File('${repository.path}/parser.test.js').writeAsString('test();');
      await File('${repository.path}/package.json')
          .writeAsString('{"devDependencies":{"jest":"29","vitest":"3"}}');
      final result = await const SliceCheckRunner().run(
          repositoryPath: repository.path, changedFiles: ['parser.test.js']);
      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.summary, contains('Both Jest and Vitest'));
    });

    test('preview deduplicates packages and identifies each working directory',
        () async {
      const files = [
        'api/pkg/a_test.go',
        'api/pkg/b_test.go',
        'ui/test/start_test.dart'
      ];
      await File('${repository.path}/api/go.mod').create(recursive: true);
      await File('${repository.path}/api/go.mod')
          .writeAsString('module example.com/api\n');
      await File('${repository.path}/ui/pubspec.yaml').create(recursive: true);
      await writeGoTest(repository, 'api/pkg/a_test.go', 'TestAlpha');
      await writeGoTest(repository, 'api/pkg/b_test.go', 'TestBeta');
      for (final file in ['ui/test/start_test.dart']) {
        await File('${repository.path}/$file').create(recursive: true);
      }
      final preview =
          await const SliceCheckRunner().preview(repository.path, files);
      expect(preview, [
        r"api  ·  go test -v -run '^(TestAlpha|TestBeta)$' ./pkg  (package compiles; only matching tests run)",
        'ui  ·  flutter test test/start_test.dart'
      ]);
    });

    test('runs only the named test from a selected Go test file', () async {
      await File('${repository.path}/go.mod')
          .writeAsString('module example.com/otto\n');
      await writeGoTest(repository, 'pkg/selected_test.go', 'TestSelected');
      await writeGoTest(repository, 'pkg/related_test.go', 'TestRelated');

      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['pkg/selected_test.go'],
      );

      expect(result.status, SliceCheckStatus.passed, reason: result.output);
      expect(result.checkedFiles, ['pkg/selected_test.go']);
      expect(result.command,
          contains(r"go test -v -run '^(TestSelected)$' ./pkg"));
      expect(result.output, contains('=== RUN   TestSelected'));
      expect(result.output, isNot(contains('=== RUN   TestRelated')));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('does not broaden a Go test file with no named tests to its package',
        () async {
      await File('${repository.path}/go.mod')
          .writeAsString('module example.com/otto\n');
      await Directory('${repository.path}/pkg').create(recursive: true);
      await File('${repository.path}/pkg/helpers_test.go')
          .writeAsString('package pkg\nfunc helper() {}\n');

      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['pkg/helpers_test.go'],
      );

      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.command, isEmpty);
      expect(result.summary, contains('No top-level Test or Example'));
    });

    test('runs the whole package when a selected Go file defines TestMain',
        () async {
      await File('${repository.path}/go.mod')
          .writeAsString('module example.com/otto\n');
      final mainTest = File('${repository.path}/pkg/main_test.go');
      await mainTest.parent.create(recursive: true);
      await mainTest.writeAsString('''
package selected_test
import (
  "os"
  "testing"
)
func TestMain(m *testing.M) { os.Exit(m.Run()) }
func TestSelected(t *testing.T) {}
''');
      await writeGoTest(repository, 'pkg/related_test.go', 'TestRelated');

      const runner = SliceCheckRunner();
      expect(await runner.preview(repository.path, ['pkg/main_test.go']), [
        '.  ·  go test -v ./pkg  (TestMain requires the whole package)',
      ]);
      final result = await runner.run(
        repositoryPath: repository.path,
        changedFiles: const ['pkg/main_test.go'],
      );

      expect(result.status, SliceCheckStatus.passed, reason: result.output);
      expect(result.output, contains('=== RUN   TestSelected'));
      expect(result.output, contains('=== RUN   TestRelated'));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('resolves Flutter dependencies once per package per run', () async {
      const files = [
        'ui/test/a_test.dart',
        'other/test/a_test.dart',
        'ui/test/a_test.dart',
        'ui/test/b_test.dart'
      ];
      for (final path in ['ui/pubspec.yaml', 'other/pubspec.yaml', ...files]) {
        await File('${repository.path}/$path').create(recursive: true);
      }
      const runner = SliceCheckRunner();
      expect(await runner.preview(repository.path, files), [
        'ui  ·  flutter test test/a_test.dart',
        'other  ·  flutter test test/a_test.dart',
        'ui  ·  flutter test --no-pub test/b_test.dart',
      ]);
      expect(await runner.preview(repository.path, [files.last]),
          ['ui  ·  flutter test test/b_test.dart']);
    });

    test('missing targets cannot give a partial selection a passing status',
        () async {
      await File('${repository.path}/go.mod')
          .writeAsString('module example.com/otto\n');
      await File('${repository.path}/one_test.go')
          .writeAsString('package main\n');
      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['one_test.go', 'missing_test.go'],
      );
      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.summary, contains('missing'));
    });

    test('ignores paths outside the repository', () async {
      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['../outside_test.go'],
      );

      expect(result.status, SliceCheckStatus.unavailable);
      expect(result.command, isEmpty);
    });

    test('returns a stopped state when checks are cancelled before launch',
        () async {
      await File('${repository.path}${Platform.pathSeparator}go.mod')
          .writeAsString('module example.com/otto\n\ngo 1.22\n');
      await File('${repository.path}${Platform.pathSeparator}example_test.go')
          .writeAsString('package main\n');
      final cancellation = SliceCheckCancellation()..cancel();

      final result = await const SliceCheckRunner().run(
        repositoryPath: repository.path,
        changedFiles: const ['example_test.go'],
        cancellation: cancellation,
      );

      expect(result.status, SliceCheckStatus.stopped);
      expect(result.summary, contains('stopped'));
      expect(result.command, isEmpty);
      expect(result.checkedFiles, isEmpty);
    });
  });
}
