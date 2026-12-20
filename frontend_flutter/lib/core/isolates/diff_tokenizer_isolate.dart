import 'dart:convert';
import 'dart:isolate';
import '../../domain/models/diff_hunk.dart';
import 'syntax_highlighter_isolate.dart';

/// Request payload sent to the diff tokenizer isolate.
class DiffTokenizeRequest {
  final String rawUnifiedDiff;
  final List<dynamic> workingTreeHunks;
  final Map<String, String> contentHashes;
  final Map<String, String> gitObjectHashes;
  final bool shouldHighlightSyntax;

  const DiffTokenizeRequest({
    required this.rawUnifiedDiff,
    this.workingTreeHunks = const [],
    this.contentHashes = const {},
    this.gitObjectHashes = const {},
    this.shouldHighlightSyntax = true,
  });
}

/// High-performance diff parser and tokenizer running in a dedicated background Isolate.
/// Ensures 120 FPS rendering on modern displays by keeping diff parsing off the main UI isolate.
class DiffTokenizerIsolate {
  const DiffTokenizerIsolate._();

  // Git quotes paths as C strings with octal UTF-8 bytes.
  static String _path(String field, {bool prefixed = true}) {
    var path = field.replaceFirst(RegExp(r'\t?\r?$'), '');
    if (path.length >= 2 && path.startsWith('"') && path.endsWith('"')) {
      final body = path.substring(1, path.length - 1);
      final bytes = <int>[];
      var offset = 0;
      for (final match in RegExp(r'\\([0-3][0-7]{2}|.)').allMatches(body)) {
        bytes.addAll(utf8.encode(body.substring(offset, match.start)));
        final code = match[1]!;
        const escapes = {
          'a': 7,
          'b': 8,
          't': 9,
          'n': 10,
          'v': 11,
          'f': 12,
          'r': 13
        };
        bytes.add(code.length == 3
            ? int.parse(code, radix: 8)
            : escapes[code] ?? code.codeUnitAt(0));
        offset = match.end;
      }
      bytes.addAll(utf8.encode(body.substring(offset)));
      try {
        path = utf8.decode(bytes);
      } on FormatException {
        return path;
      }
    }
    return prefixed ? path.replaceFirst(RegExp(r'^[ab]/'), '') : path;
  }

  /// Parse raw unified diff string in an isolated thread.
  static Future<List<FileDiff>> parseDiffAsync(
      DiffTokenizeRequest request) async {
    return Isolate.run(() => parseDiffSync(request));
  }

  /// Synchronous parser implementation for background isolate execution.
  static List<FileDiff> parseDiffSync(DiffTokenizeRequest request) {
    final raw = request.rawUnifiedDiff;
    if (raw.trim().isEmpty) return const [];

    final rawLines = raw.split('\n');
    // Bind the rendered patch to the exact server selection from this analysis.
    final ids = <(String, String), String>{};
    for (final item
        in request.workingTreeHunks.whereType<Map<dynamic, dynamic>>()) {
      final snippet = item['diffSnippet'];
      final path = item['filePath'];
      final id = item['id'];
      if (snippet is! String || path is! String || id is! String) continue;
      final start = RegExp(r'^@@ ', multiLine: true).firstMatch(snippet)?.start;
      if (start != null)
        ids[(path, snippet.substring(start).replaceFirst(RegExp(r'\n$'), ''))] =
            id;
    }
    final patchLines = <String>[];
    final fileDiffs = <FileDiff>[];

    String? currentOldPath;
    String? currentNewPath;
    var isNew = false;
    var isDeleted = false;
    var isRenamed = false;
    var isBinary = false;
    String? oldMode;
    String? newMode;
    List<DiffHunk> currentHunks = [];

    DiffHunk? currentHunk;
    var currentHunkLines = <DiffLine>[];

    int oldLineTracker = 0;
    int newLineTracker = 0;

    void flushCurrentHunk() {
      if (currentHunk != null) {
        if (patchLines.isNotEmpty && patchLines.last.isEmpty)
          patchLines.removeLast();
        final id = ids[(currentHunk!.filePath, patchLines.join('\n'))];
        currentHunks.add(
            currentHunk!.copyWith(id: id, lines: List.from(currentHunkLines)));
        patchLines.clear();
        currentHunk = null;
        currentHunkLines = [];
      }
    }

    void flushCurrentFile() {
      flushCurrentHunk();
      if (currentNewPath != null || currentOldPath != null) {
        final filePath = currentNewPath ?? currentOldPath ?? 'unknown';
        fileDiffs.add(
          FileDiff(
            filePath: filePath,
            oldPath: currentOldPath,
            hunks: List.from(currentHunks),
            isNew: isNew,
            isDeleted: isDeleted,
            isRenamed: isRenamed,
            isBinary: isBinary,
            oldMode: oldMode,
            newMode: newMode,
            contentHash: request.contentHashes[filePath],
            gitObjectHash: request.gitObjectHashes[filePath],
          ),
        );
        currentOldPath = null;
        currentNewPath = null;
        currentHunks = [];
        isNew = false;
        isDeleted = false;
        isRenamed = false;
        isBinary = false;
        oldMode = null;
        newMode = null;
      }
    }

    for (int i = 0; i < rawLines.length; i++) {
      final line = rawLines[i];

      // Git diff file header
      if (line.startsWith('diff --git ')) {
        flushCurrentFile();
        final header = line.substring(11).trimRight();
        final mid = header.length ~/ 2;
        final split = header.length >= 5 &&
                header[mid] == ' ' &&
                header.substring(2, mid) == header.substring(mid + 3)
            ? mid
            : header.indexOf(RegExp(r' "?b/'));
        if (split > 0) {
          currentOldPath = _path(header.substring(0, split));
          currentNewPath = _path(header.substring(split + 1));
        }
        continue;
      }

      if (currentHunk == null && line.startsWith('rename from ')) {
        currentOldPath = _path(line.substring(12), prefixed: false);
        isRenamed = true;
        continue;
      }
      if (currentHunk == null && line.startsWith('rename to ')) {
        currentNewPath = _path(line.substring(10), prefixed: false);
        isRenamed = true;
        continue;
      }

      if (line.startsWith('new file mode ')) {
        isNew = true;
        newMode = line.substring('new file mode '.length).trim();
        continue;
      }
      if (line.startsWith('deleted file mode ')) {
        isDeleted = true;
        oldMode = line.substring('deleted file mode '.length).trim();
        continue;
      }
      if (line.startsWith('old mode ')) {
        oldMode = line.substring('old mode '.length).trim();
        continue;
      }
      if (line.startsWith('new mode ')) {
        newMode = line.substring('new mode '.length).trim();
        continue;
      }
      final indexMode = RegExp(r'^index \S+\.\.\S+ (\d+)$').firstMatch(line);
      if (indexMode != null) {
        oldMode ??= indexMode.group(1);
        newMode ??= indexMode.group(1);
        continue;
      }
      if (line.startsWith('similarity index ')) {
        isRenamed = true;
        continue;
      }
      if (line.startsWith('Binary files ') ||
          line.startsWith('GIT binary patch')) {
        isBinary = true;
        continue;
      }

      if (currentHunk == null && line.startsWith('--- ')) {
        if (!isNew) {
          currentOldPath = _path(line.substring(4));
          if (isDeleted) currentNewPath = currentOldPath;
        }
        continue;
      }

      if (currentHunk == null && line.startsWith('+++ ')) {
        if (!isDeleted) {
          currentNewPath = _path(line.substring(4));
        }
        continue;
      }

      // Hunk header: @@ -oldStart,oldLines +newStart,newLines @@ optional header
      if (line.startsWith('@@ ')) {
        flushCurrentHunk();

        final match = RegExp(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)')
            .firstMatch(line);
        if (match != null) {
          final oldStart = int.tryParse(match.group(1) ?? '1') ?? 1;
          patchLines.add(line);
          final oldLines = int.tryParse(match.group(2) ?? '1') ?? 1;
          final newStart = int.tryParse(match.group(3) ?? '1') ?? 1;
          final newLines = int.tryParse(match.group(4) ?? '1') ?? 1;
          final headerText = match.group(5)?.trim() ?? '';

          oldLineTracker = oldStart;
          newLineTracker = newStart;

          final filePath = currentNewPath ?? currentOldPath ?? 'unknown';

          currentHunk = DiffHunk(
            filePath: filePath,
            oldStart: oldStart,
            oldLines: oldLines,
            newStart: newStart,
            newLines: newLines,
            header: headerText,
            lines: [],
          );
        }
        continue;
      }

      // Inside hunk content lines
      if (currentHunk != null) {
        patchLines.add(line);
        final filePath = currentNewPath ?? currentOldPath ?? 'unknown';

        if (line.startsWith('+')) {
          final content = line.substring(1);
          final tokens = request.shouldHighlightSyntax
              ? SyntaxHighlighterIsolate.highlightLineSync(content, filePath)
              : const <SyntaxToken>[];

          currentHunkLines.add(
            DiffLine(
              type: DiffLineType.addition,
              content: content,
              newLineNumber: newLineTracker,
              syntaxTokens: tokens,
            ),
          );
          newLineTracker++;
        } else if (line.startsWith('-')) {
          final content = line.substring(1);
          final tokens = request.shouldHighlightSyntax
              ? SyntaxHighlighterIsolate.highlightLineSync(content, filePath)
              : const <SyntaxToken>[];

          currentHunkLines.add(
            DiffLine(
              type: DiffLineType.deletion,
              content: content,
              oldLineNumber: oldLineTracker,
              syntaxTokens: tokens,
            ),
          );
          oldLineTracker++;
        } else if (line.startsWith(' ')) {
          final content = line.substring(1);
          final tokens = request.shouldHighlightSyntax
              ? SyntaxHighlighterIsolate.highlightLineSync(content, filePath)
              : const <SyntaxToken>[];

          currentHunkLines.add(
            DiffLine(
              type: DiffLineType.context,
              content: content,
              oldLineNumber: oldLineTracker,
              newLineNumber: newLineTracker,
              syntaxTokens: tokens,
            ),
          );
          oldLineTracker++;
          newLineTracker++;
        } else if (line.startsWith(r'\ No newline at end of file')) {
          // ignore or record trailing newline marker
        }
      }
    }

    flushCurrentFile();
    return fileDiffs;
  }
}
