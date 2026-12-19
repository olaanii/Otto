import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;

bool isNodeTest(String file) =>
    RegExp(r'(?:^|[._-])(test|spec)\.(?:js|jsx|mjs|cjs|ts|tsx)$',
            caseSensitive: false)
        .hasMatch(p.posix.basename(file.replaceAll('\\', '/')));

bool isSupportedTest(String file) {
  final name = p.posix.basename(file.replaceAll('\\', '/'));
  return isNodeTest(file) ||
      name.endsWith('_test.go') ||
      name.endsWith('_test.dart') ||
      (name.endsWith('.py') &&
          (name.startsWith('test_') || name.endsWith('_test.py')));
}

/// Map a source path to likely tests without walking the repository.
Iterable<String> testCandidates(String file) sync* {
  final path = file.replaceAll('\\', '/');
  if (p.posix.isAbsolute(path) ||
      p.windows.isAbsolute(path) ||
      path.contains(':') ||
      path.split('/').contains('..')) return;
  if (isSupportedTest(path)) {
    yield path;
    return;
  }
  if (path.endsWith('.go')) {
    yield path.substring(0, path.length - 3) + '_test.go';
    return;
  }
  if (path.endsWith('.py')) {
    final dir = p.posix.dirname(path);
    final name = p.posix.basenameWithoutExtension(path);
    final root = dir == '.' ? '' : '$dir/';
    yield '${root}test_$name.py';
    yield '${root}${name}_test.py';
    // Mirror the source hierarchy under tests. In src-layout projects the
    // src directory is a packaging root rather than part of the test path.
    final dirs = dir == '.' ? <String>[] : dir.split('/');
    if (dirs.isNotEmpty && dirs.first == 'src') dirs.removeAt(0);
    final testDir = ['tests', ...dirs].join('/');
    yield '$testDir/test_$name.py';
    yield '$testDir/${name}_test.py';
    return;
  }
  final js = RegExp(r'\.(js|jsx|mjs|cjs|ts|tsx)$').firstMatch(path);
  if (js != null) {
    final dir = p.posix.dirname(path);
    final name = p.posix.basenameWithoutExtension(path);
    final ext = js.group(1)!;
    final root = dir == '.' ? '' : '$dir/';
    final dirs = dir == '.' ? <String>[] : dir.split('/');
    if (dirs.isNotEmpty && dirs.first == 'src') dirs.removeAt(0);
    final testDir = ['tests', ...dirs].join('/');
    for (final suffix in ['test', 'spec']) {
      yield '$root$name.$suffix.$ext';
      yield '${root}__tests__/$name.$suffix.$ext';
      yield '$testDir/$name.$suffix.$ext';
    }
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

// Go runs the whole package even when the user selects one test filename.
// Use this same scope for discovery, draft reports and failed-check gates.
String? goPackage(String file) {
  final path = file.replaceAll('\\', '/');
  if (!path.endsWith('.go') ||
      path.startsWith('/') ||
      path.contains(':') ||
      path.split('/').contains('..')) return null;
  return p.posix.dirname(p.posix.normalize(path));
}

Set<String> matchingTargets(Iterable<String> files, Iterable<String> targets) {
  final candidates = files.expand(testCandidates).toSet();
  final packages = files.map(goPackage).whereType<String>().toSet();
  return targets
      .where((target) =>
          candidates.contains(target.replaceAll('\\', '/')) ||
          (target.endsWith('_test.go') && packages.contains(goPackage(target))))
      .toSet();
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
    // A Go suite often uses a different basename from its implementation.
    // One representative is enough. Never walk subdirectories or follow links.
    final dirs = files
        .where((f) => !f.endsWith('_test.go'))
        .map(goPackage)
        .whereType<String>()
        .toSet()
      ..removeAll(result.map(goPackage).whereType<String>());
    for (final dir in dirs) {
      try {
        final folder = Directory(p.normalize(p.join(root, dir)));
        final resolved = folder.resolveSymbolicLinksSync();
        if (!p.equals(root, resolved) && !p.isWithin(root, resolved)) continue;
        String? first;
        for (final entry in folder.listSync(followLinks: false)) {
          if (entry is! File) continue;
          final name = p.basename(entry.path);
          if (!name.endsWith('_test.go') ||
              name.startsWith('.') ||
              name.startsWith('_')) continue;
          if (first == null || name.compareTo(first) < 0) first = name;
        }
        if (first != null) result.add(dir == '.' ? first : '$dir/$first');
      } on FileSystemException {
        continue;
      }
    }
  } on FileSystemException {
    return [];
  }
  return result.toList()..sort();
}
