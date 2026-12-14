import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/widgets/commit_validation_state.dart';

Widget _harness(CommitValidationState state, {List<String>? actions}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CommitValidationStatePanel(
            state: state,
            onViewWorkingChanges: () => actions?.add('working changes'),
            onReviewSlicingRules: () => actions?.add('slicing rules'),
            onEditSlicingInstructions: () => actions?.add('edit instructions'),
            onReviewChangedFiles: () => actions?.add('changed files'),
            onEditMessage: () => actions?.add('edit message'),
          ),
        ),
      ),
    );

void main() {
  testWidgets('test unavailable state avoids implying checks passed',
      (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(_harness(
      CommitValidationState.testsUnavailable,
      actions: actions,
    ));

    expect(find.text('Test results unavailable'), findsOneWidget);
    expect(
        find.text('No test run linked to selected slice #42'), findsOneWidget);
    expect(
      find.text('Run checks on this slice before approving the commit.'),
      findsOneWidget,
    );
    expect(find.text('View working changes'), findsOneWidget);

    await tester.tap(find.text('View working changes'));
    expect(actions, ['working changes']);
  });

  testWidgets('193/80 LOC state exposes instruction and rule recovery actions',
      (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
        _harness(CommitValidationState.overLocLimit, actions: actions));

    expect(find.text('193 / 80 changed lines'), findsOneWidget);
    expect(find.text('113 lines over the limit'), findsOneWidget);
    expect(
      find.text(
          'Edit the slicing instructions to regroup these changes, or adjust the line limit in slicing rules.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Review slicing rules'));
    await tester.tap(find.text('Edit slicing instructions'));
    expect(actions, ['slicing rules', 'edit instructions']);
  });

  testWidgets('5/3 file state offers changed-file and rules review',
      (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
        _harness(CommitValidationState.tooManyFiles, actions: actions));

    expect(find.text('5 / 3 files'), findsOneWidget);
    expect(find.text('2 files over the limit'), findsOneWidget);
    expect(
      find.text('Review the changed files and move some to another slice.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Review slicing rules'));
    await tester.tap(find.text('Review changed files'));
    expect(actions, ['slicing rules', 'changed files']);
  });

  testWidgets('invalid prefix state keeps message repair as the next action',
      (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
        _harness(CommitValidationState.invalidPrefix, actions: actions));

    expect(find.text('Choose a conventional commit prefix'), findsOneWidget);
    expect(
      find.text(
          'Return to the commit message, select a supported conventional prefix, then review it again.'),
      findsOneWidget,
    );
    expect(
      find.text(
          'The prefix “update” is not supported. Edit the message, choose a supported prefix, then review it again.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Edit message'));
    expect(actions, ['edit message']);
  });
}
