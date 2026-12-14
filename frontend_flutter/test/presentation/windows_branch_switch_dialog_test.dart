import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_branch_switch_dialog.dart';

void main() {
  Future<void> openDialog(
    WidgetTester tester, {
    required bool verified,
    required bool dirty,
    String? taskWarning,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => WindowsBranchSwitchDialog.show(
              context,
              repositoryName: 'Otto',
              repositoryPath: r'C:\src\otto',
              currentBranch: 'main',
              localBranches: const ['main', 'develop'],
              isWorktreeStatusVerified: verified,
              hasUncommittedChanges: dirty,
              taskWarning: taskWarning,
            ),
            child: const Text('Open switch dialog'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open switch dialog'));
    await tester.pumpAndSettle();
  }

  testWidgets('selects a local branch and returns it on confirmation',
      (tester) async {
    late Future<String?> selection;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => selection = WindowsBranchSwitchDialog.show(
              context,
              repositoryName: 'Otto',
              repositoryPath: r'C:\src\otto',
              currentBranch: 'main',
              localBranches: const ['main', 'develop'],
              isWorktreeStatusVerified: true,
              hasUncommittedChanges: false,
            ),
            child: const Text('Open switch dialog'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open switch dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Current branch'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('develop').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Switch branch'));
    await tester.pumpAndSettle();
    expect(await selection, 'develop');
    expect(find.text('Switch branch'), findsNothing);
  });

  testWidgets('dirty or unverified worktree disables confirmation',
      (tester) async {
    await openDialog(tester, verified: true, dirty: true);
    final dirtyConfirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Switch branch'),
    );
    expect(dirtyConfirm.onPressed, isNull);
    expect(
      find.text(
          'Uncommitted changes remain in this worktree. Review or save them before switching.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await openDialog(tester, verified: false, dirty: false);
    final unverifiedConfirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Switch branch'),
    );
    expect(unverifiedConfirm.onPressed, isNull);
    expect(
      find.text(
          'Working tree status is not verified. Refresh it before switching.'),
      findsOneWidget,
    );
  });

  testWidgets('shows the live task warning without hiding it', (tester) async {
    await openDialog(
      tester,
      verified: true,
      dirty: false,
      taskWarning: 'An agent reports unfinished work.',
    );
    expect(find.text('An agent reports unfinished work.'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('develop').last);
    await tester.pumpAndSettle();
    final confirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Switch branch'),
    );
    expect(confirm.onPressed, isNotNull);
  });
}
