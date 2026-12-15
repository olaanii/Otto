import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/core/platform/related_tests.dart';

void main() {
  test('failure excerpt strips terminal colors and skips progress output', () {
    const result = SliceCheckResult(
      status: SliceCheckStatus.failed,
      summary: 'exit 1',
      command: 'go test .',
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

    test('preview deduplicates packages and identifies each working directory',
        () async {
      const files = [
        'api/pkg/a_test.go',
        'api/pkg/b_test.go',
        'ui/test/start_test.dart'
      ];
      for (final file in ['api/go.mod', 'ui/pubspec.yaml', ...files]) {
        await File('${repository.path}/$file').create(recursive: true);
      }
      final preview =
          await const SliceCheckRunner().preview(repository.path, files);
      expect(preview, [
        'api  ·  go test ./pkg  (whole package)',
        'ui  ·  flutter test test/start_test.dart'
      ]);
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
