import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/usecases/resolve_proposal_hunks.dart';

DiffHunk hunk(String id, String file) => DiffHunk(
    id: id,
    filePath: file,
    oldStart: 1,
    oldLines: 1,
    newStart: 1,
    newLines: 1,
    header: '',
    lines: []);
AtomicCommitUnit proposal(String id, List<ProposalHunkRef>? refs) =>
    AtomicCommitUnit(
        id: id, summary: 'change', branchName: 'branch', proposedHunks: refs);
void main() {
  final a = hunk('a', 'a.dart');
  final b = hunk('b', 'b.dart');
  final diffs = [
    FileDiff(filePath: 'a.dart', hunks: [a]),
    FileDiff(filePath: 'b.dart', hunks: [b])
  ];
  const ar = ProposalHunkRef(id: 'a', filePath: 'a.dart');
  const br = ProposalHunkRef(id: 'b', filePath: 'b.dart');
  test('preserves returned membership and resolves exact submitted hunks', () {
    final parsed = AtomicCommitUnit.fromJson(proposal('one', [ar]).toJson());
    expect(parsed.proposedHunks!.single.id, 'a');
    final mapped = resolveProposalHunks([
      parsed,
      proposal('two', [br])
    ], diffs);
    expect(identical(mapped['one']!.single, a), isTrue);
    expect(identical(mapped['two']!.single, b), isTrue);
  });
  test(
      'rejects absent, unknown, repeated, mismatched and incomplete membership',
      () {
    for (final entries in <List<AtomicCommitUnit>>[
      [proposal('one', null)],
      [
        proposal('one',
            [const ProposalHunkRef(id: 'unknown', filePath: 'a.dart'), br])
      ],
      [
        proposal('one', [ar, ar, br])
      ],
      [
        proposal(
            'one', [const ProposalHunkRef(id: 'a', filePath: 'b.dart'), br])
      ],
      [
        proposal('one', [ar])
      ],
      [
        proposal('one', [ar]),
        proposal('one', [br])
      ],
    ]) {
      expect(() => resolveProposalHunks(entries, diffs), throwsFormatException);
    }
  });
  test('rejects ambiguous input identities', () {
    expect(
        () => resolveProposalHunks([
              proposal('one', [ar])
            ], [
              FileDiff(filePath: 'a.dart', hunks: [a, a])
            ]),
        throwsFormatException);
  });
  test('resolves metadata-only paths without inventing hunk membership', () {
    final metadata = FileDiff(filePath: 'assets/logo.png', hunks: [], isBinary: true);
    final unit = AtomicCommitUnit(
      id: 'binary', summary: 'update logo', branchName: 'main',
      changedFiles: const ['assets/logo.png'], proposedHunks: const [],
    );
    expect(resolveProposalHunks([unit], [metadata])['binary'], isEmpty);
  });
  test('rejects a metadata-only proposal for an unknown file', () {
    final unit = AtomicCommitUnit(
      id: 'binary', summary: 'update logo', branchName: 'main',
      changedFiles: const ['assets/missing.png'], proposedHunks: const [],
    );
    expect(() => resolveProposalHunks([unit], [
      FileDiff(filePath: 'assets/logo.png', hunks: [], isBinary: true)
    ]), throwsFormatException);
  });
}
