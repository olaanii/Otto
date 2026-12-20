import 'package:flutter/material.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/models/diff_hunk.dart';
import 'desktop_controls.dart' as desk;

Future<bool?> reviewLocalCommit(
  BuildContext context, {
  required String title,
  required String branch,
  String? repository,
  required String? base,
  required List<DiffHunk> hunks,
  List<String> changedFiles = const [],
  required SliceCheckResult? check,
  required bool live,
  required ValueNotifier<bool> invalidated,
}) {
  final files = <String, (int, int)>{};
  for (final hunk in hunks) {
    final count = files[hunk.filePath] ?? (0, 0);
    files[hunk.filePath] =
        (count.$1 + hunk.additionsCount, count.$2 + hunk.deletionsCount);
  }
  for (final path in changedFiles) {
    files.putIfAbsent(path, () => (0, 0));
  }
  return showDialog<bool>(
    context: context,
    builder: (dialog) => desk.DialogKeys(
      child: Center(
          child: Padding(
        padding: const EdgeInsets.all(20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 570),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: desk.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: desk.rule)),
          child: DefaultTextStyle(
              style: desk.face(13),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Review local commit',
                      style: desk.face(18, weight: FontWeight.w600)),
                  const SizedBox(height: 14),
                  Flexible(
                      child: SingleChildScrollView(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                        Text(title,
                            style: desk.face(14, weight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Text(
                            '${repository == null ? '' : '$repository · '}Commit branch · $branch',
                            style: desk.face(13, color: desk.accent)),
                        if (base != null && base != branch)
                          Text('Planning base · $base'),
                        const desk.Hairline(height: 24),
                        Text(
                            '${files.length} ${files.length == 1 ? "file" : "files"} · ${hunks.length} ${hunks.length == 1 ? "hunk" : "hunks"}',
                            style: desk.face(12, color: desk.quiet)),
                        for (final file in files.entries)
                          Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: Text(file.key)),
                                    const SizedBox(width: 12),
                                    Text('+${file.value.$1}',
                                        style: desk.face(12, color: desk.leaf)),
                                    const SizedBox(width: 8),
                                    Text('−${file.value.$2}',
                                        style: desk.face(12,
                                            color: const Color(0xffef9794))),
                                  ])),
                        Align(
                            alignment: Alignment.centerLeft,
                            child: desk.SurfaceAction(
                                bare: true,
                                onPressed: () => showSliceDiff(dialog, hunks),
                                child: const Text('View full diff'))),
                        const desk.Hairline(height: 24),
                        Text(
                            check?.summary ??
                                'No checks recorded for this slice.',
                            style: desk.face(13,
                                color: check?.passed == true
                                    ? desk.leaf
                                    : desk.ember)),
                        const SizedBox(height: 8),
                        Text(
                            live
                                ? 'Otto will commit only these hunks locally and keep watching for edits. Nothing will be pushed.'
                                : 'Otto will commit only these hunks locally. Nothing will be pushed.',
                            style: desk.face(12, color: desk.quiet)),
                      ]))),
                  const SizedBox(height: 18),
                  ValueListenableBuilder<bool>(
                    valueListenable: invalidated,
                    builder: (_, changed, __) => changed
                        ? Semantics(
                            liveRegion: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                    'This commit can no longer be verified. Review the latest changes before committing.',
                                    style: desk.face(13, color: desk.ember)),
                                const SizedBox(height: 10),
                                Align(
                                    alignment: Alignment.centerRight,
                                    child: desk.SurfaceAction(
                                        autofocus: true,
                                        onPressed: () =>
                                            Navigator.pop(dialog, false),
                                        child: const Text('Back to plan'))),
                              ],
                            ))
                        : Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                                desk.SurfaceAction(
                                    bare: true,
                                    autofocus: true,
                                    onPressed: () =>
                                        Navigator.pop(dialog, false),
                                    child: const Text('Cancel')),
                                desk.SurfaceAction(
                                    primary: true,
                                    onPressed: hunks.isEmpty
                                        ? null
                                        : () => Navigator.pop(dialog, true),
                                    child: const Text('Commit locally')),
                              ]),
                  ),
                ],
              )),
        ),
      )),
    ),
  );
}

/// Render the exact proposal in memory. A new disk read could show edits that
/// were never selected for this commit.
Future<void> showSliceDiff(
  BuildContext context,
  List<DiffHunk> hunks, {
  String title = 'Proposed changes',
  List<String> changedFiles = const [],
}) {
  final rows = <(String, String, String, Color)>[];
  final hunksByFile = hunks.map((hunk) => hunk.filePath).toSet();
  for (final h in hunks) {
    rows.add(('', '', h.filePath, desk.accent));
    rows.add(('', '', h.header, desk.quiet));
    var old = h.oldStart;
    var next = h.newStart;
    for (final line in h.lines) {
      final add = line.type == DiffLineType.addition;
      final del = line.type == DiffLineType.deletion;
      if (!add && !del && line.type != DiffLineType.context) continue;
      final left = add ? '' : (line.oldLineNumber ?? old).toString();
      final right = del ? '' : (line.newLineNumber ?? next).toString();
      if (!add) old++;
      if (!del) next++;
      rows.add((
        left,
        right,
        '${add ? "+" : del ? "−" : " "} ${line.content}',
        add
            ? desk.leaf
            : del
                ? const Color(0xffef9794)
                : desk.ink
      ));
    }
  }
  for (final path
      in changedFiles.where((path) => !hunksByFile.contains(path))) {
    rows.add((
      '',
      '',
      '$path · Binary or metadata-only change; no text diff is available.',
      desk.accent,
    ));
  }
  return showDialog<void>(
      context: context,
      builder: (dialog) => desk.DialogKeys(
              child: Center(
            child: Padding(
                padding: const EdgeInsets.all(20),
                child: Container(
                  constraints:
                      const BoxConstraints(maxWidth: 960, maxHeight: 720),
                  decoration: BoxDecoration(
                      color: desk.panel,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: desk.rule)),
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Row(children: [
                      Expanded(
                          child: Text(title,
                              style: desk.face(16, weight: FontWeight.w600))),
                      desk.SurfaceAction(
                          bare: true,
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Close')),
                    ]),
                    const desk.Hairline(height: 16),
                    Expanded(
                        child: SelectionArea(
                            child: ListView.builder(
                                itemCount: rows.length,
                                itemBuilder: (_, i) {
                                  final (left, right, content, color) = rows[i];
                                  if (left.isEmpty && right.isEmpty)
                                    return Padding(
                                        padding: EdgeInsets.only(
                                            top: color == desk.accent ? 14 : 3,
                                            bottom: 5),
                                        child: Text(content,
                                            style: desk.face(12,
                                                color: color,
                                                weight: FontWeight.w600)));
                                  final code = desk
                                      .face(12, color: color)
                                      .copyWith(
                                          fontFamily: 'Consolas', height: 1.55);
                                  return ColoredBox(
                                      color: color == desk.ink
                                          ? Colors.transparent
                                          : color.withValues(alpha: 0.07),
                                      child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            for (final number in [left, right])
                                              SizedBox(
                                                  width: 44,
                                                  child: Text(number,
                                                      textAlign:
                                                          TextAlign.right,
                                                      style: code.copyWith(
                                                          color: desk.quiet))),
                                            const SizedBox(width: 12),
                                            Expanded(
                                                child:
                                                    Text(content, style: code)),
                                          ]));
                                }))),
                  ]),
                )),
          )));
}
