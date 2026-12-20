import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_slice_checks.dart';

void main() {
  final commits = List.generate(
      7,
      (i) => AtomicCommitUnit(
            id: 'id$i',
            type: 'fix',
            summary: 'update item $i',
            branchName: 'feature-$i',
            changedFiles: ['lib/part$i.dart', 'test/case$i.dart'],
            additions: i == 3 ? 90 : 10,
          ));
  SliceCheckResult result(SliceCheckStatus status) => SliceCheckResult(
        status: status,
        summary: '',
        command: '',
        output: '',
        checkedFiles: const [],
      );
  late String selected;
  late bool opened;
  setUp(() {
    selected = 'id0';
    opened = false;
  });
  Widget app({String? running = 'id6'}) => MaterialApp(
          home: Scaffold(
        body: StatefulBuilder(
            builder: (context, update) => WindowsSliceChecks(
                  commits: commits,
                  policy: const GuardrailPolicy(),
                  selectedId: selected,
                  runningId: running,
                  results: {
                    'id1': result(SliceCheckStatus.failed),
                    'id2': result(SliceCheckStatus.stopped),
                    'id3': result(SliceCheckStatus.passed),
                    'id4': result(SliceCheckStatus.timedOut),
                    'id5': result(SliceCheckStatus.unavailable),
                    'id6': result(SliceCheckStatus.passed),
                    'removed': result(SliceCheckStatus.failed),
                  },
                  onSelect: (id) => update(() => selected = id),
                  onOpenStack: () => opened = true,
                )),
      ));

  testWidgets(
      'counts current slices, keeping policy issues independent from outcomes',
      (tester) async {
    await tester.pumpWidget(app());
    expect(find.text('All  7'), findsOneWidget);
    expect(find.text('Passed  1'), findsOneWidget);
    expect(find.text('Running  1'), findsOneWidget);
    await tester.tap(find.text('Failed  1'));
    await tester.pumpAndSettle();
    expect(selected, 'id1');
    expect(find.text('02'), findsOneWidget);
    expect(find.text('Passed'), findsNothing);
    await tester.tap(find.text('Rule issues  1'));
    await tester.pumpAndSettle();
    expect(selected, 'id3');
    expect(find.text('Passed'), findsOneWidget);
    expect(find.text('LOC 90 / 80'), findsOneWidget);
    expect(
      find.byTooltip('Commit exceeds LOC threshold (90 > 80 LOC)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Incomplete  3'));
    await tester.pumpAndSettle();
    for (final label in ['Stopped', 'Timed out', 'Unavailable']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Timed out'));
    await tester.pumpAndSettle();
    expect(selected, 'id4');
    await tester.tap(find.text('View stack'));
    expect(opened, isTrue);
  });

  testWidgets(
      'search follows the matched file or branch and recovers from no results',
      (tester) async {
    tester.view.physicalSize = const Size(340, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app());
    await tester.enterText(find.byType(TextField), 'CASE4');
    await tester.pumpAndSettle();
    expect(find.text('test/case4.dart'), findsOneWidget);
    expect(selected, 'id4');
    await tester.enterText(find.byType(TextField), 'feature-2');
    await tester.pumpAndSettle();
    expect(selected, 'id2');
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    await tester.tap(find.text('No matches · Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('All  7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected running check stays visible when it finishes',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Running  1'));
    await tester.pumpAndSettle();
    expect(selected, 'id6');
    await tester.pumpWidget(app(running: null));
    await tester.pumpAndSettle();
    expect(find.text('Running  1'), findsNothing);
    expect(find.text('Passed  2'), findsOneWidget);
    expect(find.text('fix: update item 6'), findsOneWidget);
  });
}
