import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/usecases/group_local_changes.dart';
import 'package:otto_frontend/domain/usecases/resolve_proposal_hunks.dart';

FileDiff changed(String path, {int lines = 1}) => FileDiff(
      filePath: path,
      hunks: [
        DiffHunk(
          id: path,
          filePath: path,
          oldStart: 1,
          oldLines: 0,
          newStart: 1,
          newLines: lines,
          header: 'new code',
          lines: List.generate(lines,
              (i) => DiffLine(type: DiffLineType.addition, content: 'line $i')),
        ),
      ],
    );

void main() {
  test('keeps binary files with no text hunks in local commit proposals', () {
    final binary = FileDiff(
      filePath: 'public/assets/icon.webp',
      hunks: const [],
      isBinary: true,
    );
    final plan = groupLocalChanges(
      [binary],
      'main',
      const GuardrailPolicy(),
    );
    expect(plan.single.changedFiles, ['public/assets/icon.webp']);
    expect(plan.single.proposedHunks, isEmpty);
    expect(resolveProposalHunks(plan, [binary])[plan.single.id], isEmpty);
  });

  test('balances ordered hunks on each side of a blocked edit', () {
    const sizes = [40, 40, 6, 94, 35, 35, 10, 5];
    final file = changed('docs/guide.md').copyWith(hunks: [
      for (var i = 0; i < sizes.length; i++)
        changed('docs/guide.md', lines: sizes[i])
            .hunks
            .single
            .copyWith(id: 'h$i', newStart: 1 + i * 100),
    ]);
    final plan = groupLocalChanges(
        [file], 'main', const GuardrailPolicy(maxLocPerCommit: 80));
    expect(plan.map((c) => c.totalLoc), [40, 46, 94, 35, 50]);
    expect(plan.where((c) => c.description != null).single.totalLoc, 94);
    expect(resolveProposalHunks(plan, [file]).values.expand((v) => v),
        orderedEquals(file.hunks));
  });

  test('keeps dotfiles readable in proposed commit titles', () {
    final plan = groupLocalChanges(
        [changed('demo/.gitignore'), changed('demo/probe.go')],
        'main',
        const GuardrailPolicy(maxLocPerCommit: 10));
    expect(plan.single.summary, 'update .gitignore, probe');
  });

  test('mirrored test trees resolve duplicate basenames without guessing', () {
    expect(
        matchingTestSources([
          'lib/search/parser.dart',
          'test/search/parser_test.dart',
          'lib/sync/parser.dart',
          'test/sync/parser_test.dart',
          'test/parser_test.dart',
          'test/search/parser_test.go',
        ]),
        {
          'test/search/parser_test.dart': 'lib/search/parser.dart',
          'test/sync/parser_test.dart': 'lib/sync/parser.dart',
        });
  });

  test('keeps a split source follow-up test apart from unrelated edits', () {
    final source = changed('lib/parser.dart', lines: 6);
    final files = [
      source.copyWith(hunks: [
        source.hunks.single,
        source.hunks.single.copyWith(id: 'next', newStart: 22)
      ]),
      changed('test/parser_test.dart'),
      changed('lib/settings.dart')
    ];
    final plan = groupLocalChanges(
        files, 'main', const GuardrailPolicy(maxLocPerCommit: 10));
    expect(plan.map((c) => c.changedFiles), [
      ['lib/parser.dart', 'lib/settings.dart'],
      ['lib/parser.dart'],
      ['test/parser_test.dart'],
    ]);
    expect(plan[2].type, 'test');
  });

  test('fills split source chunks with nearby files without exceeding policy',
      () {
    const policy = GuardrailPolicy(maxLocPerCommit: 10, maxFilesPerCommit: 3);
    final source = changed('lib/editor.dart', lines: 6);
    final splitSource = source.copyWith(hunks: [
      source.hunks.single,
      source.hunks.single.copyWith(id: 'editor-2', newStart: 20),
    ]);
    final files = [splitSource, changed('lib/settings.dart', lines: 4)];

    final plan = groupLocalChanges(files, 'main', policy);

    expect(plan, hasLength(2));
    expect(plan.map((unit) => unit.totalLoc), [10, 6]);
    expect(plan.first.changedFiles, ['lib/editor.dart', 'lib/settings.dart']);
    for (final unit in plan) {
      expect(policy.validateCommit(unit), isEmpty);
    }
    expect(resolveProposalHunks(plan, files).values.expand((h) => h),
        unorderedEquals(files.expand((file) => file.hunks)));
  });

  test('split source test remains after source chunks and is not backfilled',
      () {
    const policy = GuardrailPolicy(maxLocPerCommit: 10, maxFilesPerCommit: 3);
    final source = changed('lib/parser.dart', lines: 6);
    final splitSource = source.copyWith(hunks: [
      source.hunks.single,
      source.hunks.single.copyWith(id: 'parser-2', newStart: 20),
    ]);
    final testFile = changed('test/parser_test.dart', lines: 2);
    final nearby = changed('lib/settings.dart', lines: 4);

    final plan = groupLocalChanges(
        [splitSource, testFile, nearby], 'main', policy);

    expect(plan, hasLength(3));
    expect(plan.first.changedFiles, ['lib/parser.dart', 'lib/settings.dart']);
    expect(plan[1].changedFiles, ['lib/parser.dart']);
    expect(plan.last.changedFiles, ['test/parser_test.dart']);
    expect(plan.map((unit) => unit.totalLoc), [10, 6, 2]);
    for (final unit in plan) {
      expect(policy.validateCommit(unit), isEmpty);
    }
    expect(resolveProposalHunks(plan, [splitSource, testFile, nearby])
        .values.expand((h) => h),
        unorderedEquals([...splitSource.hunks, ...testFile.hunks, ...nearby.hunks]));
  });

  test('does not move a test before a full source commit', () {
    final plan = groupLocalChanges([
      changed('src/a.dart', lines: 2),
      changed('src/b.dart', lines: 10),
      changed('test/b_test.dart', lines: 2),
    ], 'main', const GuardrailPolicy(maxLocPerCommit: 10));
    expect(plan.map((c) => c.changedFiles.single),
        ['src/a.dart', 'src/b.dart', 'test/b_test.dart']);
  });

  test('fills earlier space without splitting pairs or crossing folders', () {
    const policy = GuardrailPolicy(maxLocPerCommit: 10, maxFilesPerCommit: 3);
    final files = [
      changed('src/a.dart', lines: 6),
      changed('src/b.dart', lines: 8),
      changed('src/c.dart', lines: 2),
      changed('test/c_test.dart', lines: 2),
      changed('src/d.dart', lines: 1),
      changed('other/e.dart', lines: 1),
    ];
    final plan = groupLocalChanges(files, 'main', policy);
    expect(plan.map((c) => c.totalLoc), [10, 9, 1]);
    expect(plan.first.changedFiles,
        ['src/a.dart', 'src/c.dart', 'test/c_test.dart']);
    expect(plan.last.changedFiles, ['other/e.dart']);
    expect(resolveProposalHunks(plan, files).values.expand((v) => v),
        unorderedEquals(files.expand((f) => f.hunks)));
  });

  test(
      'splits large edits only between hunks and preserves complete membership',
      () {
    const policy = GuardrailPolicy(maxLocPerCommit: 4);
    final source = changed('lib/editor.dart', lines: 2);
    final file = source.copyWith(hunks: [
      for (var i = 0; i < 5; i++)
        source.hunks.single.copyWith(id: 'h$i', newStart: 1 + i * 10),
    ]);
    final plan = groupLocalChanges([file], 'main', policy);
    expect(plan.map((c) => c.totalLoc), [4, 4, 2]);
    expect(plan.last.summary, 'update editor (part 3 of 3)');
    final resolved = resolveProposalHunks(plan, [file]);
    expect(resolved.values.expand((h) => h), orderedEquals(file.hunks));
    for (final special in [
      file.copyWith(isDeleted: true),
      file.copyWith(isRenamed: true),
      file.copyWith(isBinary: true),
      file.copyWith(isNew: true)
    ]) {
      final blocked = groupLocalChanges([special], 'main', policy).single;
      expect(blocked.description, contains('4-line limit'));
    }
  });

  test('reserves room for a source and matching test together', () {
    const policy = GuardrailPolicy(maxFilesPerCommit: 2);
    final files = [
      changed('lib/a.dart'),
      changed('test/b_test.dart'),
      changed('lib/b.dart')
    ];
    final plan = groupLocalChanges(files, 'main', policy);
    expect(plan.last.changedFiles, ['lib/b.dart', 'test/b_test.dart']);
  });

  test('long filenames respect the summary limit even across Unicode', () {
    final file = changed('lib/${'🧩' * 60}.dart');
    final plan = groupLocalChanges([file], 'main', const GuardrailPolicy());
    expect(const GuardrailPolicy().validateCommit(plan.single), isEmpty);
    expect(plan.single.summary.endsWith('…'), isTrue);
    expect(plan.single.summary.runes, isNot(contains(0xfffd)));
  });

  test('30 files retain complete, disjoint membership under file limits', () {
    const policy = GuardrailPolicy(maxFilesPerCommit: 3);
    final files = [for (var i = 0; i < 30; i++) changed('lib/file$i.dart')];
    final plan = groupLocalChanges(files, 'main', policy);
    expect(plan, hasLength(10));
    final resolved = resolveProposalHunks(plan, files);
    expect(resolved.values.expand((h) => h), hasLength(30));
    for (final slice in plan) {
      expect(policy.validateCommit(slice), isEmpty);
    }
  });

  test('line limits separate files without silently dropping oversized files',
      () {
    const policy = GuardrailPolicy(maxLocPerCommit: 3);
    final files = [
      changed('src/a.dart', lines: 2),
      changed('src/b.dart', lines: 2),
      changed('src/c.dart', lines: 4),
    ];
    final plan = groupLocalChanges(files, 'main', policy);
    expect(plan.map((p) => p.totalLoc), [2, 2, 4]);
    expect(policy.validateCommit(plan.last), isNotEmpty);
    expect(resolveProposalHunks(plan, files), hasLength(3));
  });
}
