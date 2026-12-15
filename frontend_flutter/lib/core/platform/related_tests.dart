import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;

/// Map a source path to likely tests without walking the repository.
Iterable<String> testCandidates(String file) sync* {
  final path = file.replaceAll('\\', '/');
  if (p.posix.isAbsolute(path) ||
      p.windows.isAbsolute(path) ||
      path.contains(':') ||
      path.split('/').contains('..')) return;
  if (path.endsWith('_test.go') || path.endsWith('_test.dart')) {
    yield path;
    return;
  }
  if (path.endsWith('.go')) {
    yield path.substring(0, path.length - 3) + '_test.go';
    return;
  }
  if (!path.endsWith('.dart')) return;
  final parts = path.split('/');
  final lib = parts.lastIndexOf('lib');
  if (lib < 0) return;
  final prefix = [...parts.take(lib), 'test'];
  final relative = parts.skip(lib + 1).toList();
  relative.last =
      p.posix.basenameWithoutExtension(relative.last) + '_test.dart';
  yield [...prefix, ...relative].join('/');
  if (relative.length > 1) yield [...prefix, relative.last].join('/');
  if (relative.length > 2)
    yield [...prefix, relative.first, relative.last].join('/');
  if (relative.first == 'presentation') {
    yield [...prefix, 'widget', relative.last].join('/');
  }
}

// Keep the worker closure separate from widget callbacks and their timers.
Future<List<String>> discoverRelatedTests(
        String repository, List<String> files) =>
    Isolate.run(() => relatedTests(repository, files));

/// Called outside the UI isolate. Ignore inaccessible and external links.
List<String> relatedTests(String repository, List<String> files) {
  final result = <String>{};
  try {
    final root = Directory(repository).resolveSymbolicLinksSync();
    for (final path in files.expand(testCandidates).toSet()) {
      try {
        final file = File(p.join(root, path));
        if (file.existsSync() &&
            p.isWithin(root, file.resolveSymbolicLinksSync())) {
          result.add(path);
        }
      } on FileSystemException {
        continue;
      }
    }
  } on FileSystemException {
    return [];
  }
  return result.toList()..sort();
}
