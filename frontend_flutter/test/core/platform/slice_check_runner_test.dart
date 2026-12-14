import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';

void main() {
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
      expect(result.checkedFiles, ['example_test.go']);
    });
  });
}
