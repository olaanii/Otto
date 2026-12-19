import '../../core/constants/guardrail_defaults.dart';
import '../models/atomic_commit_unit.dart';
import '../models/diff_hunk.dart';
import '../models/guardrail_policy.dart';

/// A mirrored test path identifies a source even when a monorepo has
/// several files with the same name. Ambiguous matches stay independent.
Map<String, String> matchingTestSources(Iterable<String> paths) {
  final byName = <String, List<String>>{};
  final byPath = <String, List<String>>{};
  final tests = <String>[];
  for (final path in paths.toSet()) {
    if (_isTest(path)) {
      tests.add(path);
      continue;
    }
    (byName[_fileKey(path)] ??= []).add(path);
    (byPath[_mirrorKey(path)] ??= []).add(path);
  }
  final matches = <String, String>{};
  for (final test in tests) {
    final candidates = byPath[_mirrorKey(test)] ?? byName[_fileKey(test)];
    if (candidates?.length == 1) matches[test] = candidates!.single;
  }
  return matches;
}

bool _isTest(String path) =>
    RegExp(r'(^|/)(tests?/|__tests__/|test_)|[._-](test|spec)\.')
        .hasMatch(path);

String _fileKey(String path) => path
    .split('/')
    .last
    .replaceFirst(RegExp(r'^test_|[._-](test|spec)(?=\.[^.]+$)'), '');

String _mirrorKey(String path) {
  final parts = path.split('/');
  parts.last = _fileKey(path);
  // Preserve the package prefix and feature subdirectories.
  final root = parts.lastIndexWhere(
      const {'lib', 'src', 'test', 'tests', '__tests__'}.contains);
  if (root != -1) parts[root] = '';
  return parts.join('/');
}

/// A fast, offline first pass. Pair tests with a unique matching source file
/// even when the tests live in a separate tree. Only split at real hunk
/// boundaries so approval can reference the daemon's original identities.
List<AtomicCommitUnit> groupLocalChanges(
    List<FileDiff> files, String branch, GuardrailPolicy policy) {
  String path(FileDiff file) => file.filePath.replaceAll('\\', '/');
  String stem(FileDiff file) {
    final name = path(file).split('/').last;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final label = base.replaceFirst(RegExp(r'^test_|[._-](test|spec)$'), '');
    return label.isEmpty ? name : label;
  }

  bool test(FileDiff file) => _isTest(path(file));
  final matches =
      matchingTestSources(files.where((f) => f.hunks.isNotEmpty).map(path));
  final groups = <String, List<FileDiff>>{};
  for (final file in files) {
    if (file.hunks.isEmpty) continue;
    final name = matches[path(file)] ?? path(file);
    final slash = name.lastIndexOf('/');
    final key = slash < 0 ? name : name.substring(0, slash + 1);
    (groups[key] ??= []).add(file);
  }
  final batches = <List<FileDiff>>[];
  final parts = <FileDiff, String>{};
  int size(FileDiff file) => file.additions + file.deletions;
  void splitLargeFile(
      FileDiff file, Map<List<FileDiff>, int> availableBatches) {
    final chunks = <List<DiffHunk>>[];
    final weights = [
      for (final hunk in file.hunks) hunk.additionsCount + hunk.deletionsCount
    ];
    var start = 0;
    while (start < weights.length) {
      if (weights[start] > policy.maxLocPerCommit) {
        chunks.add([file.hunks[start++]]);
        continue;
      }
      // Isolate blocked hunks. Balance each remaining contiguous run without
      // increasing the minimum number of commits or changing source order.
      var end = start;
      var largest = 0;
      var total = 0;
      while (end < weights.length && weights[end] <= policy.maxLocPerCommit) {
        final weight = weights[end++];
        if (weight > largest) largest = weight;
        total += weight;
      }
      int partition(int limit, {bool emit = false}) {
        var first = start;
        var lines = 0;
        var count = 1;
        for (var i = start; i < end; i++) {
          if (lines + weights[i] > limit) {
            if (emit) chunks.add(file.hunks.sublist(first, i));
            first = i;
            lines = 0;
            count++;
          }
          lines += weights[i];
        }
        if (emit) chunks.add(file.hunks.sublist(first, end));
        return count;
      }

      var high = policy.maxLocPerCommit;
      final partsNeeded = partition(high);
      var low = (total + partsNeeded - 1) ~/ partsNeeded;
      if (low < largest) low = largest;
      // As the limit rises, greedy packing can only need fewer parts.
      while (low < high) {
        final mid = low + (high - low) ~/ 2;
        if (partition(mid) <= partsNeeded) {
          high = mid;
        } else {
          low = mid + 1;
        }
      }
      partition(low, emit: true);
      start = end;
    }
    for (var i = 0; i < chunks.length; i++) {
      final section = file.copyWith(hunks: chunks[i]);
      parts[section] = ' (part ${i + 1} of ${chunks.length})';
      final batch = <FileDiff>[section];
      batches.add(batch);
      final remaining = policy.maxLocPerCommit - size(section);
      if (remaining > 0 && policy.maxFilesPerCommit > 1) {
        availableBatches[batch] = remaining;
      }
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
        splitLargeFile(file, available);
        continue;
      }
      final next = i + 1 < group.length ? group[i + 1] : null;
      final pair = next != null &&
          !test(file) &&
          test(next) &&
          matches[path(next)] == path(file) &&
          policy.maxFilesPerCommit >= 2 &&
          size(file) + size(next) <= policy.maxLocPerCommit;
      final needed = size(file) + (pair ? size(next) : 0);
      // Keep source/test pairs together. Fill the tightest existing batch
      // in this folder before opening another one. Split source chunks may
      // accept nearby files when room remains, but each chunk stays ordered.
      final unit = [file, if (pair) group[++i]];
      // A test too large to pair must still follow its source, including
      // the last part of a split source. Do not backfill it ahead of that.
      final followsSource = matches.containsKey(path(file));
      List<FileDiff>? best;
      var leastSpace = policy.maxLocPerCommit + 1;
      for (final entry in available.entries) {
        if (followsSource) break;
        if (entry.key.any((existing) => path(existing) == path(file)) ||
            entry.key.length + unit.length > policy.maxFilesPerCommit ||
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
      // A standalone follow-up test belongs to its source, even when the
      // next unrelated edit in this folder would fit the remaining budget.
      if (followsSource ||
          best.length >= policy.maxFilesPerCommit ||
          leastSpace <= needed) {
        available.remove(best);
      } else {
        available[best] = leastSpace - needed;
      }
    }
  }
  // Shortest distinguishing path keeps repeated names readable in the PR menu.
  final locations = <String, Set<String>>{};
  String location(FileDiff file) => matches[path(file)] ?? path(file);
  for (final file in files.where((f) => f.hunks.isNotEmpty)) {
    (locations[stem(file)] ??= {}).add(location(file));
  }
  String displayName(FileDiff file) {
    final name = stem(file);
    final candidates = locations[name]!;
    if (candidates.length == 1) return name;
    final parts = location(file).split('/');
    String parent(String value) =>
        value.substring(0, value.lastIndexOf('/') + 1);
    final folder = parent(location(file));
    if (candidates
        .any((other) => other != location(file) && parent(other) == folder)) {
      return location(file);
    }
    for (var start = parts.length - 2; start >= 0; start--) {
      final tail = parts.skip(start).join('/');
      if (!candidates.any((other) =>
          other != location(file) &&
          (other == tail || other.endsWith('/$tail')))) {
        return [...parts.skip(start).take(parts.length - start - 1), name]
            .join('/');
      }
    }
    return location(file);
  }

  String title(List<FileDiff> group) {
    final suffix = parts[group.first] ?? '';
    final names = group.map(displayName).toSet().join(', ');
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
