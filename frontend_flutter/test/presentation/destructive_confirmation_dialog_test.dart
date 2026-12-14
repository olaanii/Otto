import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/widgets/dialogs/destructive_confirmation_dialog.dart';

class _Scenario {
  const _Scenario({
    required this.origin,
    required this.title,
    required this.description,
    required this.target,
    required this.action,
  });

  final String origin;
  final String title;
  final String description;
  final String target;
  final String action;
}

const _scenarios = <_Scenario>[
  _Scenario(
    origin: 'Branch list',
    title: 'Delete local branch?',
    description: 'Check that its commits are available elsewhere.',
    target: 'feature/cleanup · local repository / Otto',
    action: 'Delete branch',
  ),
  _Scenario(
    origin: 'Working changes',
    title: 'Discard working changes?',
    description: 'Selected uncommitted changes will be discarded.',
    target: 'Otto · main · 2 files',
    action: 'Discard changes',
  ),
  _Scenario(
    origin: 'Open session',
    title: 'Quit Otto?',
    description: 'You have work in progress.',
    target: 'Otto · active session',
    action: 'Quit Otto',
  ),
];

void main() {
  registerDesignFonts();
  Future<void> openDialog(
    WidgetTester tester,
    _Scenario scenario, {
    required VoidCallback onCancel,
    required VoidCallback onConfirm,
    bool isBusy = false,
    String? targetDetails,
    FocusNode? callerFocus,
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      theme: ThemeData(
          brightness: captureDesigns ? Brightness.dark : Brightness.light,
          splashFactory: NoSplash.splashFactory),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(scenario.origin),
                TextButton(
                  focusNode: callerFocus,
                  onPressed: () => DestructiveConfirmationDialog.show(
                    context,
                    title: scenario.title,
                    description: scenario.description,
                    targetDetails: targetDetails ?? scenario.target,
                    actionLabel: scenario.action,
                    reviewLabel: scenario.action == 'Discard changes'
                        ? 'Review diff'
                        : null,
                    onCancel: onCancel,
                    onConfirm: onConfirm,
                    isBusy: isBusy,
                  ),
                  child: const Text('Open confirmation'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    callerFocus?.requestFocus();
    if (callerFocus != null) await tester.pump();
    await tester.tap(find.text('Open confirmation'));
    if (isBusy) {
      await tester.pump(const Duration(milliseconds: 100));
    } else {
      await tester.pumpAndSettle();
    }
  }

  testWidgets('Review diff closes the discard dialog without confirming',
      (tester) async {
    var cancelled = 0;
    var confirmed = 0;
    await openDialog(
        tester, _scenarios.firstWhere((s) => s.action == 'Discard changes'),
        onCancel: () => cancelled++, onConfirm: () => confirmed++);
    await tester.tap(find.text('Review diff'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(cancelled, 1);
    expect(confirmed, 0);
  });

  testWidgets('Escape cancels and restores focus to the caller',
      (tester) async {
    final callerFocus = FocusNode(debugLabel: 'Open confirmation');
    addTearDown(callerFocus.dispose);
    var cancelled = 0;
    var confirmed = 0;
    await openDialog(
      tester,
      _scenarios.first,
      callerFocus: callerFocus,
      onCancel: () => cancelled++,
      onConfirm: () => confirmed++,
    );

    expect(callerFocus.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(cancelled, 1);
    expect(confirmed, 0);
    expect(callerFocus.hasFocus, isTrue);
  });

  testWidgets('long target details scroll while dialog actions stay visible',
      (tester) async {
    const scenario = _Scenario(
      origin: 'Working changes',
      title: 'Discard working changes?',
      description: 'Selected uncommitted changes will be discarded.',
      target: 'unused',
      action: 'Discard changes',
    );
    final targetDetails =
        List.generate(80, (index) => 'lib/src/file_$index.dart').join('\n');
    await openDialog(
      tester,
      scenario,
      targetDetails: targetDetails,
      onCancel: () {},
      onConfirm: () {},
    );

    final detailsScrollable = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Scrollable),
    );
    final scrollState = tester.state<ScrollableState>(detailsScrollable.first);
    expect(scrollState.position.maxScrollExtent, greaterThan(0));
    await tester.drag(detailsScrollable.first, const Offset(0, -240));
    await tester.pumpAndSettle();

    expect(scrollState.position.pixels, greaterThan(0));
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text(scenario.action), findsOneWidget);
    expect(tester.getRect(find.text('Cancel')).bottom,
        lessThan(tester.view.physicalSize.height));
    expect(tester.getRect(find.text(scenario.action)).bottom,
        lessThan(tester.view.physicalSize.height));
  });

  for (final scenario in _scenarios) {
    testWidgets(
        '${scenario.title} matches the Figma prompt and cancels in place',
        (tester) async {
      var cancelled = 0;
      var confirmed = 0;
      await openDialog(tester, scenario,
          onCancel: () => cancelled++, onConfirm: () => confirmed++);

      expect(find.text(scenario.origin), findsOneWidget);
      expect(find.text(scenario.title), findsOneWidget);
      expect(find.text(scenario.description), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text(scenario.action), findsOneWidget);
      expect(find.text('Target'), findsNothing);
      expect(find.text(scenario.target), findsOneWidget);
      await captureDesign(tester, '16_${scenario.action}');
      final targetNode = tester.getSemantics(find.text(scenario.target));
      expect(targetNode.value, scenario.target);
      final panel = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Material),
      );
      final dialogSize = tester.getSize(panel.first);
      expect(dialogSize.width, closeTo(546, 1));
      expect(dialogSize.height, closeTo(310, 1));
      expect(cancelled, 0);
      expect(confirmed, 0);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      expect(confirmed, 0);
      expect(find.text(scenario.origin), findsOneWidget);
      expect(find.text(scenario.title), findsNothing);
    });

    testWidgets('${scenario.title} runs only its explicit confirmation action',
        (tester) async {
      var cancelled = 0;
      var confirmed = 0;
      await openDialog(tester, scenario,
          onCancel: () => cancelled++, onConfirm: () => confirmed++);

      await tester.tap(find.text(scenario.action));
      await tester.pumpAndSettle();
      expect(confirmed, 1);
      expect(cancelled, 0);
      expect(find.text(scenario.origin), findsOneWidget);
    });

    testWidgets('${scenario.title} disables confirmation while busy',
        (tester) async {
      var cancelled = 0;
      var confirmed = 0;
      await openDialog(tester, scenario,
          onCancel: () => cancelled++,
          onConfirm: () => confirmed++,
          isBusy: true);

      final cancel =
          tester.widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'));
      final confirm = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(cancel.onPressed, isNull);
      expect(confirm.onPressed, isNull);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(scenario.title), findsOneWidget);
      expect(cancelled, 0);
      expect(confirmed, 0);
    });
  }
}
