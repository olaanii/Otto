import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/presentation/platform/windows/local_commit_review.dart';

void main() {
  testWidgets('slice diff identifies files without text hunks', (tester) async {
    final hunk = DiffHunk(
      filePath: 'lib/example.dart',
      oldStart: 1,
      oldLines: 1,
      newStart: 1,
      newLines: 2,
      header: '@@ -1 +1,2 @@',
      lines: [
        DiffLine(
          type: DiffLineType.addition,
          content: 'final value = true;',
          newLineNumber: 1,
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showSliceDiff(
              context,
              [hunk],
              title: 'Slice diff · example',
              changedFiles: const ['lib/example.dart', 'assets/icon.png'],
            ),
            child: const Text('Open diff'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open diff'));
    await tester.pumpAndSettle();

    expect(find.text('Slice diff · example'), findsOneWidget);
    expect(
      find.text(
        'assets/icon.png · Binary or metadata-only change; no text diff is available.',
      ),
      findsOneWidget,
    );
  });
}
