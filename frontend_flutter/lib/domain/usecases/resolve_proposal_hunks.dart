import '../models/atomic_commit_unit.dart';
import '../models/diff_hunk.dart';

/// Resolves server-provided hunk identities only against the submitted diff.
/// Throws if membership is missing, ambiguous, incomplete, or inconsistent.
Map<String, List<DiffHunk>> resolveProposalHunks(
    List<AtomicCommitUnit> proposals, List<FileDiff> submittedDiffs) {
  final byId = <String, DiffHunk>{};
  for (final file in submittedDiffs) {
    for (final hunk in file.hunks) {
      if (hunk.id.isEmpty ||
          hunk.filePath != file.filePath ||
          byId.containsKey(hunk.id)) {
        throw const FormatException(
            'The submitted diff has ambiguous hunk identities.');
      }
      byId[hunk.id] = hunk;
    }
  }
  final assigned = <String>{};
  final result = <String, List<DiffHunk>>{};
  for (final proposal in proposals) {
    if (result.containsKey(proposal.id)) {
      throw const FormatException(
          'The proposal contains duplicate slice identities.');
    }
    final references = proposal.proposedHunks;
    if (references == null || references.isEmpty) {
      throw const FormatException('The proposal does not identify its hunks.');
    }
    final resolved = <DiffHunk>[];
    for (final reference in references) {
      final hunk = byId[reference.id];
      if (hunk == null ||
          reference.filePath != hunk.filePath ||
          !assigned.add(reference.id)) {
        throw const FormatException(
            'The proposal contains unknown, duplicate, or mismatched hunks.');
      }
      resolved.add(hunk);
    }
    result[proposal.id] = List.unmodifiable(resolved);
  }
  if (assigned.length != byId.length) {
    throw const FormatException(
        'The proposal does not include every submitted hunk.');
  }
  return Map.unmodifiable(result);
}
