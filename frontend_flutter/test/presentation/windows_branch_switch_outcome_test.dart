import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_branch_switch_outcome.dart';

void main() {
  registerDesignFonts();
  testWidgets('success shows selected repository and branch', (tester) async {
    var viewedChanges = false;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      theme: ThemeData(
          brightness: captureDesigns ? Brightness.dark : Brightness.light,
          splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsBranchSwitchOutcome(
          kind: WindowsBranchSwitchOutcomeKind.switched,
          repositoryName: 'Otto',
          branchName: 'develop',
          onViewWorkingChanges: () => viewedChanges = true,
        ),
      ),
    ));

    expect(find.text('Branch switched'), findsOneWidget);
    await captureDesign(tester, '14');
    expect(find.text('Otto · develop'), findsOneWidget);
    expect(find.text('Otto'), findsOneWidget);
    expect(find.text('develop'), findsOneWidget);
    await tester.tap(find.text('View working changes'));
    expect(viewedChanges, isTrue);
  });

  testWidgets('invalid repository returns to folder selection', (tester) async {
    var choseFolder = false;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsBranchSwitchOutcome(
          kind: WindowsBranchSwitchOutcomeKind.invalidRepository,
          repositoryName: 'Invalid folder',
          branchName: '',
          onChooseFolder: () => choseFolder = true,
        ),
      ),
    ));

    expect(find.text('Not a Git repository'), findsOneWidget);
    expect(find.text('Choose a folder that contains a Git working tree.'),
        findsOneWidget);
    expect(find.text('Invalid folder'), findsOneWidget);
    expect(find.text('Choose a repository first'), findsOneWidget);
    await tester.tap(find.text('Choose folder'));
    expect(choseFolder, isTrue);
  });

  testWidgets('blocked switch explains why it did not proceed', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsBranchSwitchOutcome(
          kind: WindowsBranchSwitchOutcomeKind.error,
          repositoryName: 'Otto',
          branchName: 'develop',
          errorMessage:
              'Working tree has changes. Review or save them before switching.',
        ),
      ),
    ));

    expect(find.text('Branch not switched'), findsOneWidget);
    expect(
      find.text(
          'Working tree has changes. Review or save them before switching.'),
      findsOneWidget,
    );
    expect(find.text('View working changes'), findsOneWidget);
  });
}
