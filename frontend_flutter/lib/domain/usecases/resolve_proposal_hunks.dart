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
  final filesByPath = {for (final file in submittedDiffs) file.filePath: file};
  final assignedPaths = <String>{};
  final result = <String, List<DiffHunk>>{};
  for (final proposal in proposals) {
    if (result.containsKey(proposal.id)) {
      throw const FormatException(
          'The proposal contains duplicate slice identities.');
    }
    final references = proposal.proposedHunks;
    if (references == null) {
      throw const FormatException('The proposal does not identify its hunks.');
    }
    final paths = proposal.changedFiles.isNotEmpty
        ? proposal.changedFiles.toSet()
        : references.map((reference) => reference.filePath).toSet();
    if (paths.isEmpty || paths.length != proposal.changedFiles.length && proposal.changedFiles.isNotEmpty) {
      throw const FormatException('The proposal does not identify its changed files.');
    }
    for (final path in paths) {
      if (!filesByPath.containsKey(path)) {
        throw const FormatException('The proposal contains unknown or duplicate changed files.');
      }
    }
    final hunkPaths = references.map((reference) => reference.filePath).toSet();
    for (final path in paths.where((path) => !hunkPaths.contains(path))) {
      if (filesByPath[path]!.hunks.isNotEmpty) {
        throw const FormatException('The proposal omits hunks for a changed file.');
      }
    }
    if (references.isEmpty && paths.any((path) => filesByPath[path]!.hunks.isNotEmpty)) {
      throw const FormatException('The proposal does not identify its hunks.');
    }
    final resolved = <DiffHunk>[];
    for (final reference in references) {
      final hunk = byId[reference.id];
      if (hunk == null ||
          reference.filePath != hunk.filePath ||
          !paths.contains(reference.filePath) ||
          !assigned.add(reference.id)) {
        throw const FormatException(
            'The proposal contains unknown, duplicate, or mismatched hunks.');
      }
      resolved.add(hunk);
    }
    for (final path in paths) {
      if (filesByPath[path]!.hunks.isEmpty && !assignedPaths.add(path)) {
        throw const FormatException('The proposal assigns a changed file more than once.');
      }
    }
    result[proposal.id] = List.unmodifiable(resolved);
  }
  final metadataPaths = filesByPath.values
      .where((file) => file.hunks.isEmpty)
      .map((file) => file.filePath)
      .toSet();
  if (assigned.length != byId.length ||
      !assignedPaths.containsAll(metadataPaths)) {
    throw const FormatException(
        'The proposal does not include every submitted hunk.');
  }
  return Map.unmodifiable(result);
}
