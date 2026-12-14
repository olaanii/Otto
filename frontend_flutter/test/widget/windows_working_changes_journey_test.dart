import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_working_changes.dart';

DiffHunk _hunk(String id, String path, {int additions = 1, int deletions = 1}) {
  return DiffHunk(
    id: id,
    filePath: path,
    oldStart: 12,
    oldLines: deletions,
    newStart: 12,
    newLines: additions,
    header: '@@ -12,$deletions +12,$additions @@',
    lines: [
      for (var i = 0; i < deletions; i++)
        DiffLine(
          id: '$id-del-$i',
          type: DiffLineType.deletion,
          content: 'old value $i',
          oldLineNumber: 12 + i,
        ),
      for (var i = 0; i < additions; i++)
        DiffLine(
          id: '$id-add-$i',
          type: DiffLineType.addition,
          content: 'new value $i',
          newLineNumber: 12 + i,
        ),
    ],
  );
}

FileDiff _file(
  String path, {
  List<DiffHunk>? hunks,
  bool isNew = false,
  bool isDeleted = false,
  bool isBinary = false,
}) =>
    FileDiff(
      filePath: path,
      hunks: hunks ?? [_hunk('h-${path.hashCode}', path)],
      isNew: isNew,
      isDeleted: isDeleted,
      isBinary: isBinary,
    );

Widget _subject({
  required List<FileDiff> diffs,
  int selectedFileIndex = 0,
  Set<String> selectedHunkIds = const {},
  String? diffError,
  VoidCallback? onRetryLoadDiff,
  VoidCallback? onBackToStack,
  VoidCallback? onAutoSlice,
  ValueChanged<DiffHunk>? onToggleHunk,
  ValueChanged<FileDiff>? onOpenFileLocation,
  void Function(String, String, String)? onQuickCommit,
}) =>
    MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      theme: ThemeData.dark(),
      home: Scaffold(
        body: SizedBox.expand(
          child: OttoWorkingChangesView(
            diffs: diffs,
            selectedFileIndex: selectedFileIndex,
            selectedHunkIds: selectedHunkIds,
            maxLoc: 80,
            isSplitDiff: false,
            onToggleSplitDiff: (_) {},
            onSelectFile: (_) {},
            onToggleHunk: onToggleHunk ?? (_) {},
            onViewStack: onAutoSlice ?? () {},
            diffError: diffError,
            onRetryLoadDiff: onRetryLoadDiff,
            onBackToStack: onBackToStack,
            onOpenFileLocation: onOpenFileLocation,
            onQuickCommit: onQuickCommit ?? (_, __, ___) {},
            bottomComposer: const SizedBox.shrink(),
          ),
        ),
      ),
    );

void main() {
  registerDesignFonts();
  testWidgets('shows added, deleted, and binary file states', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    FileDiff? opened;

    await tester.pumpWidget(_subject(
      diffs: [
        _file('src/added.dart', isNew: true),
        _file('src/deleted.dart', isDeleted: true),
        _file('assets/logo.png', hunks: const [], isBinary: true),
      ],
      selectedFileIndex: 2,
      onOpenFileLocation: (file) => opened = file,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Added file'), findsWidgets);
    expect(find.text('Deleted file'), findsOneWidget);
    await captureDesign(tester, '04');

    await tester.tap(find.text('logo.png'));
    await tester.pumpAndSettle();
    expect(
        find.text('Binary file changed. A line-by-line diff is unavailable.'),
        findsOneWidget);
    await tester.tap(find.text('Open file location'));
    expect(opened?.filePath, 'assets/logo.png');
  });

  testWidgets('filters changed files and clears an empty search',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(_subject(diffs: [
      _file('internal/tokenizer.go'),
      _file('internal/parser_test.go'),
      _file('docs/readme.md'),
    ]));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('working-changes-file-filter')), 'internal');
    await tester.pumpAndSettle();
    expect(find.text('2 matching files'), findsWidgets);
    expect(find.text('Unified'), findsOneWidget);

    await tester.enterText(
        find.byKey(const ValueKey('working-changes-file-filter')), 'payment');
    await tester.pumpAndSettle();
    expect(find.text('No matching files'), findsWidgets);
    expect(find.text('Search: payment'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('clear-file-search-empty')));
    await tester.pumpAndSettle();
    expect(find.text('No matching files'), findsNothing);
    expect(find.text('tokenizer.go'), findsOneWidget);
  });

  testWidgets('shows a parse error with retry and return actions',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var retries = 0;
    var backToStack = 0;

    await tester.pumpWidget(_subject(
      diffs: [_file('tokenizer.go')],
      diffError:
          'Otto couldn’t read the changes in tokenizer.go. Try loading the diff again.',
      onRetryLoadDiff: () => retries++,
      onBackToStack: () => backToStack++,
    ));
    expect(find.text('Couldn’t read the diff'), findsOneWidget);
    expect(find.textContaining('Try loading the diff again.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.tap(find.text('Back to stack'));
    expect(retries, 1);
    expect(backToStack, 1);
  });

  testWidgets('previews staged hunks before handing off to slice review',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final first = _hunk('h1', 'src/tokenizer.go');
    final second = _hunk('h2', 'src/tokenizer_test.go');
    var reviewed = 0;
    var toggled = 0;

    await tester.pumpWidget(_subject(
      diffs: [
        _file('src/tokenizer.go', hunks: [first]),
        _file('src/tokenizer_test.go', hunks: [second]),
      ],
      selectedHunkIds: const {'h1', 'h2'},
      onAutoSlice: () => reviewed++,
      onToggleHunk: (_) => toggled++,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slice-preview-heading')), findsOneWidget);
    expect(
        find.text('Showing 2 selected hunks across 2 files.'), findsOneWidget);
    expect(find.text('View repository stack'), findsOneWidget);
    expect(find.byKey(const ValueKey('diff-hunk-toggle-h2')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('review-slices')));
    await tester.tap(find.byKey(const ValueKey('review-slices')));
    expect(reviewed, 1);

    await tester.tap(find.text('Back to changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('diff-hunk-toggle-h1')));
    expect(toggled, 1);
  });

  testWidgets('shows the line guardrail and change preview action',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final oversized =
        _hunk('large', 'src/large.dart', additions: 90, deletions: 0);

    await tester.pumpWidget(_subject(
      diffs: [
        _file('src/large.dart', hunks: [oversized])
      ],
      selectedHunkIds: const {'large'},
    ));
    await tester.pumpAndSettle();
    expect(find.text('Review line limit'), findsOneWidget);
    expect(find.textContaining('10 lines over the limit'), findsOneWidget);
    await tester.tap(find.text('Preview changes'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slice-preview-heading')), findsOneWidget);
  });

  testWidgets('shows the per-commit file guardrail for staged files',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final diffs = [
      for (var i = 0; i < 4; i++)
        _file('src/file_$i.dart',
            hunks: [_hunk('file-$i', 'src/file_$i.dart')]),
    ];

    await tester.pumpWidget(_subject(
      diffs: diffs,
      selectedHunkIds: const {'file-0', 'file-1', 'file-2', 'file-3'},
    ));
    await tester.pumpAndSettle();
    expect(find.text('Review file limit'), findsOneWidget);
    expect(find.textContaining('4 files in this slice'), findsOneWidget);
    expect(find.textContaining('The limit is 3 files per commit.'),
        findsOneWidget);
  });
}
