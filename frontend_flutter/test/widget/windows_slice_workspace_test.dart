import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_slice_workspace.dart';

void main() {
  testWidgets('slice inspector shows real checks as not run until requested',
      (tester) async {
    var runCount = 0;
    final commit = AtomicCommitUnit(
      id: 'slice-1',
      summary: 'add tokenizer',
      type: 'feat',
      scope: 'diff',
      branchName: 'otto/atomic-1',
      changedFiles: const ['src/tokenizer.go', 'src/tokenizer_test.go'],
    );

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: OttoCommitInspector(
          commit: commit,
          sliceIndex: 1,
          totalSlices: 1,
          onViewSliceDiff: () {},
          onRunChecks: () => runCount++,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Not yet run for this slice.'), findsOneWidget);
    expect(find.text('View slice diff'), findsOneWidget);
    expect(find.textContaining('6 passed'), findsNothing);
    await tester.tap(find.text('Run checks'));
    expect(runCount, 1);
  });
}
