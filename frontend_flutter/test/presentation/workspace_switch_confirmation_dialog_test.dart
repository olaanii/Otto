import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/widgets/dialogs/workspace_switch_confirmation_dialog.dart';

const current = WorkspaceSwitchDetails(
  title: 'Otto / main',
  details: [
    'Repository · Otto',
    'Branch · main',
    'Draft · saved in Otto / main'
  ],
);
const target = WorkspaceSwitchDetails(
  title: 'Otto / develop',
  details: ['Repository · Otto', 'Branch · develop'],
);

Future<void> openDialog(
  WidgetTester tester, {
  required VoidCallback onStay,
  required VoidCallback onSwitch,
  required List<String> warnings,
  String? validationMessage,
  VoidCallback? onChooseRepository,
  bool isBusy = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: Builder(
        builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => WorkspaceSwitchConfirmationDialog.show(
                  context,
                  currentWorkspace: current,
                  targetWorkspace: target,
                  switchImpactSummary:
                      'The saved draft stays with Otto / main.',
                  changedWorktreeWarnings: warnings,
                  onStay: onStay,
                  onSwitch: onSwitch,
                  targetValidationMessage: validationMessage,
                  onChooseRepository: onChooseRepository,
                  isBusy: isBusy,
                ),
                child: const Text('Start switch'),
              ),
            )),
  ));
  await tester.tap(find.text('Start switch'));
  if (isBusy) {
    await tester.pump(const Duration(milliseconds: 300));
  } else {
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
      'shows caller-provided workspace facts and changed-worktree warning',
      (tester) async {
    var stayed = 0;
    var switched = 0;
    await openDialog(
      tester,
      onStay: () => stayed++,
      onSwitch: () => switched++,
      warnings: const ['2 modified files in the current worktree'],
    );

    expect(find.text('Switch repository?'), findsOneWidget);
    expect(find.text('Otto / main'), findsWidgets);
    expect(find.text('Otto / develop'), findsOneWidget);
    final warning =
        find.textContaining('2 modified files in the current worktree');
    await tester.ensureVisible(warning);
    await tester.pumpAndSettle();
    expect(warning, findsOneWidget);
    expect(
        find.text('The saved draft stays with Otto / main.'), findsOneWidget);
    expect(stayed, 0);
    expect(switched, 0);
  });

  testWidgets('stay action preserves current workspace and does not switch',
      (tester) async {
    var stayed = 0;
    var switched = 0;
    await openDialog(tester,
        onStay: () => stayed++, onSwitch: () => switched++, warnings: const []);

    await tester.tap(find.text('Stay on Otto / main'));
    await tester.pumpAndSettle();
    expect(stayed, 1);
    expect(switched, 0);
    expect(find.text('Switch repository?'), findsNothing);
  });

  testWidgets('switch invokes only the supplied switch callback',
      (tester) async {
    var stayed = 0;
    var switched = 0;
    await openDialog(tester,
        onStay: () => stayed++, onSwitch: () => switched++, warnings: const []);

    await tester.tap(find.text('Switch repository'));
    await tester.pumpAndSettle();
    expect(switched, 1);
    expect(stayed, 0);
  });

  testWidgets(
      'invalid target cannot switch and returns to repository selection',
      (tester) async {
    var switched = 0;
    var choseRepository = 0;
    await openDialog(
      tester,
      onStay: () {},
      onSwitch: () => switched++,
      warnings: const [],
      validationMessage: 'Choose a folder that contains a Git working tree.',
      onChooseRepository: () => choseRepository++,
    );

    expect(find.text('Choose a valid repository'), findsOneWidget);
    expect(find.text('Choose a folder that contains a Git working tree.'),
        findsOneWidget);
    expect(find.text('Switch repository'), findsNothing);
    await tester.tap(find.text('Choose repository'));
    await tester.pumpAndSettle();
    expect(choseRepository, 1);
    expect(switched, 0);
  });

  testWidgets('busy confirmation cannot be dismissed or switched again',
      (tester) async {
    var stayed = 0;
    var switched = 0;
    await openDialog(
      tester,
      onStay: () => stayed++,
      onSwitch: () => switched++,
      warnings: const ['2 modified files remain in Otto / main.'],
      isBusy: true,
    );

    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Switch repository?'), findsOneWidget);
    expect(
      find.textContaining('2 modified files remain in Otto / main.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    expect(stayed, 0);
    expect(switched, 0);
  });
}
