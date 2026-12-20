import 'package:uuid/uuid.dart';

/// Type of line within a unified diff.
enum DiffLineType {
  context,
  addition,
  deletion,
  hunkHeader,
  fileHeader,
}

/// Token representation for high-speed syntax highlighted rendering.
class SyntaxToken {
  final String text;
  final String? colorHex;
  final bool isKeyword;
  final bool isString;
  final bool isComment;
  final bool isType;

  const SyntaxToken({
    required this.text,
    this.colorHex,
    this.isKeyword = false,
    this.isString = false,
    this.isComment = false,
    this.isType = false,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'colorHex': colorHex,
        'isKeyword': isKeyword,
        'isString': isString,
        'isComment': isComment,
        'isType': isType,
      };

  factory SyntaxToken.fromJson(Map<String, dynamic> json) => SyntaxToken(
        text: json['text'] as String,
        colorHex: json['colorHex'] as String?,
        isKeyword: json['isKeyword'] as bool? ?? false,
        isString: json['isString'] as bool? ?? false,
        isComment: json['isComment'] as bool? ?? false,
        isType: json['isType'] as bool? ?? false,
      );
}

/// A single line in a diff hunk.
class DiffLine {
  final String id;
  final DiffLineType type;
  final String content;
  final int? oldLineNumber;
  final int? newLineNumber;
  final bool isSelected;
  final List<SyntaxToken> syntaxTokens;

  DiffLine({
    String? id,
    required this.type,
    required this.content,
    this.oldLineNumber,
    this.newLineNumber,
    this.isSelected = true,
    this.syntaxTokens = const [],
  }) : id = id ?? const Uuid().v4();

  DiffLine copyWith({
    String? id,
    DiffLineType? type,
    String? content,
    int? oldLineNumber,
    int? newLineNumber,
    bool? isSelected,
    List<SyntaxToken>? syntaxTokens,
  }) {
    return DiffLine(
      id: id ?? this.id,
      type: type ?? this.type,
      content: content ?? this.content,
      oldLineNumber: oldLineNumber ?? this.oldLineNumber,
      newLineNumber: newLineNumber ?? this.newLineNumber,
      isSelected: isSelected ?? this.isSelected,
      syntaxTokens: syntaxTokens ?? this.syntaxTokens,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'content': content,
        'oldLineNumber': oldLineNumber,
        'newLineNumber': newLineNumber,
        'isSelected': isSelected,
        'syntaxTokens': syntaxTokens.map((t) => t.toJson()).toList(),
      };

  factory DiffLine.fromJson(Map<String, dynamic> json) => DiffLine(
        id: json['id'] as String?,
        type: DiffLineType.values.firstWhere(
          (e) => e.name == json['type'],
          orElse: () => DiffLineType.context,
        ),
        content: json['content'] as String,
        oldLineNumber: json['oldLineNumber'] as int?,
        newLineNumber: json['newLineNumber'] as int?,
        isSelected: json['isSelected'] as bool? ?? true,
        syntaxTokens: (json['syntaxTokens'] as List<dynamic>?)
                ?.map((t) => SyntaxToken.fromJson(t as Map<String, dynamic>))
                .toList() ??
            const [],
      );
}

/// A hunk within a diff representing a contiguous chunk of changes.
class DiffHunk {
  final String? diffSnippet;
  final String id;
  final String filePath;
  final int oldStart;
  final int oldLines;
  final int newStart;
  final int newLines;
  final String header;
  final List<DiffLine> lines;
  final bool isSelected;

  DiffHunk({
    this.diffSnippet,
    String? id,
    required this.filePath,
    required this.oldStart,
    required this.oldLines,
    required this.newStart,
    required this.newLines,
    required this.header,
    required this.lines,
    this.isSelected = true,
  }) : id = id ?? const Uuid().v4();

  int get additionsCount =>
      lines.where((l) => l.type == DiffLineType.addition).length;
  int get deletionsCount =>
      lines.where((l) => l.type == DiffLineType.deletion).length;

  DiffHunk copyWith({
    String? id,
    String? filePath,
    int? oldStart,
    int? oldLines,
    int? newStart,
    int? newLines,
    String? header,
    List<DiffLine>? lines,
    bool? isSelected,
  }) {
    return DiffHunk(
      diffSnippet: lines == null && header == null && filePath == null
          ? diffSnippet
          : null,
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      oldStart: oldStart ?? this.oldStart,
      oldLines: oldLines ?? this.oldLines,
      newStart: newStart ?? this.newStart,
      newLines: newLines ?? this.newLines,
      header: header ?? this.header,
      lines: lines ?? this.lines,
      isSelected: isSelected ?? this.isSelected,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        if (diffSnippet != null) 'diffSnippet': diffSnippet,
        'oldStart': oldStart,
        'oldLines': oldLines,
        'newStart': newStart,
        'newLines': newLines,
        'header': header,
        'lines': lines.map((l) => l.toJson()).toList(),
        'isSelected': isSelected,
      };

  factory DiffHunk.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'];
    final snippet = json['diffSnippet']?.toString() ?? '';
    final snippetLines = snippet.split('\n');
    // A daemon patch can include the file and mode headers before @@.
    // Counting --- and +++ as edits changes the submitted partition.
    final start = snippetLines.indexWhere((line) => line.startsWith('@@ '));
    final snippetHeader = start < 0 ? '' : snippetLines[start];
    final header = json['header'] as String? ?? snippetHeader;
    final headerMatch = RegExp(
      r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@',
    ).firstMatch(header);
    final parsedLines = rawLines is List
        ? rawLines
            .whereType<Map<dynamic, dynamic>>()
            .map((line) => DiffLine.fromJson(
                  Map<String, dynamic>.from(line),
                ))
            .toList()
        : _linesFromDiffSnippet(
            start < 0 ? snippetLines : snippetLines.sublist(start + 1),
            snippetHeader);
    return DiffHunk(
      diffSnippet: json['diffSnippet'] as String?,
      id: json['id'] as String?,
      filePath: json['filePath'] as String,
      oldStart: json['oldStart'] as int? ??
          int.tryParse(headerMatch?.group(1) ?? '') ??
          1,
      oldLines: json['oldLines'] as int? ??
          int.tryParse(headerMatch?.group(2) ?? '') ??
          0,
      newStart: json['newStart'] as int? ??
          int.tryParse(headerMatch?.group(3) ?? '') ??
          1,
      newLines: json['newLines'] as int? ??
          int.tryParse(headerMatch?.group(4) ?? '') ??
          0,
      header: header,
      lines: parsedLines,
      isSelected: json['isSelected'] as bool? ?? true,
    );
  }

  static List<DiffLine> _linesFromDiffSnippet(
    List<String> snippetLines,
    String header,
  ) {
    final result = <DiffLine>[];
    for (final line in snippetLines) {
      if (line == header || line.startsWith('\\ No newline at end of file')) {
        continue;
      }
      if (line.startsWith('+')) {
        result.add(DiffLine(
          type: DiffLineType.addition,
          content: line.substring(1),
        ));
      } else if (line.startsWith('-')) {
        result.add(DiffLine(
          type: DiffLineType.deletion,
          content: line.substring(1),
        ));
      } else if (line.startsWith(' ')) {
        result.add(DiffLine(
          type: DiffLineType.context,
          content: line.substring(1),
        ));
      }
    }
    return result;
  }
}

/// Diff summary for an individual file.
class FileDiff {
  final String filePath;
  final String? oldPath;
  final List<DiffHunk> hunks;
  final bool isNew;
  final bool isDeleted;
  final bool isRenamed;
  final bool isBinary;
  final String? oldMode;
  final String? newMode;
  final String? contentHash;
  final String? gitObjectHash;

  const FileDiff({
    required this.filePath,
    this.oldPath,
    required this.hunks,
    this.isNew = false,
    this.isDeleted = false,
    this.isRenamed = false,
    this.isBinary = false,
    this.oldMode,
    this.newMode,
    this.contentHash,
    this.gitObjectHash,
  });

  int get additions => hunks.fold(0, (sum, hunk) => sum + hunk.additionsCount);
  int get deletions => hunks.fold(0, (sum, hunk) => sum + hunk.deletionsCount);

  FileDiff copyWith({
    String? filePath,
    String? oldPath,
    List<DiffHunk>? hunks,
    bool? isNew,
    bool? isDeleted,
    bool? isRenamed,
    bool? isBinary,
    String? oldMode,
    String? newMode,
    String? contentHash,
    String? gitObjectHash,
  }) {
    return FileDiff(
      filePath: filePath ?? this.filePath,
      oldPath: oldPath ?? this.oldPath,
      hunks: hunks ?? this.hunks,
      isNew: isNew ?? this.isNew,
      isDeleted: isDeleted ?? this.isDeleted,
      isRenamed: isRenamed ?? this.isRenamed,
      isBinary: isBinary ?? this.isBinary,
      oldMode: oldMode ?? this.oldMode,
      newMode: newMode ?? this.newMode,
      contentHash: contentHash ?? this.contentHash,
      gitObjectHash: gitObjectHash ?? this.gitObjectHash,
    );
  }
}
