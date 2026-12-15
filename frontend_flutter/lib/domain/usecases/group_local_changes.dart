import '../../core/constants/guardrail_defaults.dart';
import '../models/atomic_commit_unit.dart';
import '../models/diff_hunk.dart';
import '../models/guardrail_policy.dart';

/// A fast, offline first pass. Pair tests with a unique matching source file
/// even when the tests live in a separate tree. Only split at real hunk
/// boundaries so approval can reference the daemon's original identities.
List<AtomicCommitUnit> groupLocalChanges(
    List<FileDiff> files, String branch, GuardrailPolicy policy) {
  String path(FileDiff file) => file.filePath.replaceAll('\\', '/');
  String stem(FileDiff file) => path(file)
      .split('/')
      .last
      .replaceFirst(RegExp(r'\.[^.]+$'), '')
      .replaceFirst(RegExp(r'^test_|[._-](test|spec)$'), '');
  bool test(FileDiff file) =>
      RegExp(r'(^|/)(tests?/|__tests__/|test_)|[._-](test|spec)\.')
          .hasMatch(path(file));

  final sources = <String, List<FileDiff>>{};
  for (final file in files) {
    if (!test(file)) (sources[stem(file)] ??= []).add(file);
  }
  final groups = <String, List<FileDiff>>{};
  for (final file in files) {
    if (file.hunks.isEmpty) continue;
    final matches = sources[stem(file)];
    final source = test(file) && matches?.length == 1 ? matches!.single : file;
    final name = path(source);
    final slash = name.lastIndexOf('/');
    final key = slash < 0 ? name : name.substring(0, slash + 1);
    (groups[key] ??= []).add(file);
  }
  final batches = <List<FileDiff>>[];
  final parts = <FileDiff, String>{};
  int size(FileDiff file) => file.additions + file.deletions;
  void splitLargeFile(FileDiff file) {
    final chunks = <List<DiffHunk>>[];
    var lines = 0;
    for (final hunk in file.hunks) {
      final count = hunk.additionsCount + hunk.deletionsCount;
      if (chunks.isEmpty || lines + count > policy.maxLocPerCommit) {
        chunks.add([]);
        lines = 0;
      }
      chunks.last.add(hunk);
      lines += count;
    }
    for (var i = 0; i < chunks.length; i++) {
      final section = file.copyWith(hunks: chunks[i]);
      parts[section] = ' (part ${i + 1} of ${chunks.length})';
      batches.add([section]);
    }
  }

  for (final group in groups.values) {
    group.sort((a, b) {
      final byName = stem(a).compareTo(stem(b));
      if (byName != 0) return byName;
      if (test(a) != test(b)) return test(a) ? 1 : -1;
      return path(a).compareTo(path(b));
    });
    final available = <List<FileDiff>, int>{};
    for (var i = 0; i < group.length; i++) {
      final file = group[i];
      if (size(file) > policy.maxLocPerCommit &&
          file.hunks.length > 1 &&
          !file.isBinary &&
          !file.isNew &&
          !file.isDeleted &&
          !file.isRenamed) {
        splitLargeFile(file);
        continue;
      }
      final next = i + 1 < group.length ? group[i + 1] : null;
      final pair = next != null &&
          !test(file) &&
          test(next) &&
          stem(next) == stem(file) &&
          policy.maxFilesPerCommit >= 2 &&
          size(file) + size(next) <= policy.maxLocPerCommit;
      final needed = size(file) + (pair ? size(next) : 0);
      // Keep source/test pairs together. Fill the tightest existing batch
      // in this folder before opening another one. Never move split hunks.
      final unit = [file, if (pair) group[++i]];
      // A test too large to pair must still follow its source, including
      // the last part of a split source. Do not backfill it ahead of that.
      final followsSource = test(file) && sources[stem(file)]?.length == 1;
      List<FileDiff>? best;
      var leastSpace = policy.maxLocPerCommit + 1;
      for (final entry in available.entries) {
        if (followsSource) break;
        if (entry.key.length + unit.length > policy.maxFilesPerCommit ||
            entry.value < needed ||
            entry.value >= leastSpace) continue;
        best = entry.key;
        leastSpace = entry.value;
      }
      if (best == null) {
        best = [];
        batches.add(best);
        leastSpace = policy.maxLocPerCommit;
      }
      best.addAll(unit);
      if (best.length >= policy.maxFilesPerCommit || leastSpace <= needed) {
        available.remove(best);
      } else {
        available[best] = leastSpace - needed;
      }
    }
  }
  String title(List<FileDiff> group) {
    final suffix = parts[group.first] ?? '';
    final names = group.map(stem).toSet().join(', ');
    final base = 'update $names';
    final limit = GuardrailDefaults.maxCommitSummaryLength - suffix.length;
    if (base.length <= limit) return '$base$suffix';
    var end = limit - 1;
    if ((base.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
    return '${base.substring(0, end)}…$suffix';
  }

  return [
    for (final group in batches)
      AtomicCommitUnit(
        type: group.every(test) ? 'test' : 'chore',
        summary: title(group),
        description: group.any((f) => size(f) > policy.maxLocPerCommit)
            ? 'Exceeds the ${policy.maxLocPerCommit}-line limit. Review slicing rules before committing.'
            : null,
        branchName: branch,
        changedFiles: [for (final file in group) file.filePath],
        additions: group.fold<int>(0, (n, f) => n + f.additions),
        deletions: group.fold<int>(0, (n, f) => n + f.deletions),
        proposedHunks: [
          for (final file in group)
            for (final h in file.hunks)
              ProposalHunkRef(id: h.id, filePath: file.filePath),
        ],
      ),
  ];
}
