import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/presentation/platform/windows/plan_checks.dart';
import 'package:otto_frontend/presentation/platform/windows/plan_review.dart';
import 'package:otto_frontend/presentation/platform/windows/review_question.dart';

class _QuietCheckRunner extends SliceCheckRunner {
  @override
  Future<SliceCheckResult> run({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) async {
    cancellation?.onProgress?.call(1, 1, 'go test ./pkg');
    await cancellation?.whenCancelled;
    return const SliceCheckResult(
      status: SliceCheckStatus.stopped,
      summary: 'Checks were stopped by the user.',
      command: 'go test ./pkg',
      output: '',
      checkedFiles: [],
    );
  }
}

void main() {
  testWidgets('quiet long-running checks explain why output may be delayed',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final checks = PlanChecks(
      runner: _QuietCheckRunner(),
      repository: r'C:\repo',
      verify: () async => true,
    );
    final commit = AtomicCommitUnit(
      summary: 'update package',
      branchName: 'main',
      changedFiles: const ['pkg/pkg_test.go'],
      additions: 1,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => PlanReview(
                commits: [commit],
                membership: {commit.id: const []},
                repository: r'C:\repo',
                verify: () async => true,
                checks: checks,
                retryTargets: const {},
                unfinishedTargets: const {},
                policy: const GuardrailPolicy(),
                omittedFiles: const [],
              ),
            ),
            child: const Text('Open local review'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open local review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run selected checks (1)'));
    await tester.pump();
    expect(find.textContaining('No test output yet.'), findsNothing);
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('No test output yet.'), findsOneWidget);
    expect(find.textContaining('resolving dependencies or compiling'),
        findsOneWidget);
    await tester.tap(find.text('Stop checks'));
    await tester.pumpAndSettle();
    expect(find.text('Checks were stopped by the user.'), findsOneWidget);
    checks.dispose();
  });

  testWidgets('review flags unsupported source files for manual checks',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final checks = PlanChecks(
      runner: const SliceCheckRunner(),
      repository: r'C:\repo',
      verify: () async => true,
    );
    final commit = AtomicCommitUnit(
      summary: 'update session',
      branchName: 'main',
      changedFiles: const ['native/src/session.rs'],
      additions: 8,
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => PlanReview(
                commits: [commit],
                membership: {commit.id: const []},
                repository: r'C:\repo',
                verify: () async => true,
                checks: checks,
                retryTargets: const {},
                unfinishedTargets: const {},
                policy: const GuardrailPolicy(),
                omittedFiles: const [],
              ),
            ),
            child: const Text('Open local review'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open local review'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Manual checks needed · 1 source file'),
        findsOneWidget);
    expect(find.textContaining('Automated results do not cover them.'),
        findsOneWidget);
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining(
            'Manual checks required; Otto has no built-in runner for `native/src/session.rs`.'),
        findsOneWidget);
    checks.dispose();
  });

  testWidgets('local review hands off to Review & publish', (tester) async {
    final checks = PlanChecks(
      runner: const SliceCheckRunner(),
      repository: r'C:\repo',
      verify: () async => true,
    );
    var publishReviewOpened = false;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => PlanReview(
                commits: const [],
                membership: const {},
                repository: r'C:\repo',
                verify: () async => true,
                checks: checks,
                retryTargets: const {},
                unfinishedTargets: const {},
                policy: const GuardrailPolicy(),
                omittedFiles: const [],
                onOpenPublishReview: () => publishReviewOpened = true,
              ),
            ),
            child: const Text('Open local review'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open local review'));
    await tester.pumpAndSettle();
    expect(find.text('Preview only. Nothing is published.'), findsOneWidget);
    expect(find.text('Open Review & publish'), findsOneWidget);

    await tester.tap(find.text('Open Review & publish'));
    await tester.pumpAndSettle();
    expect(publishReviewOpened, isTrue);
    expect(find.text('Preview only. Nothing is published.'), findsNothing);

    checks.dispose();
  });

  testWidgets('agent review draft names the proposed groups and changed files',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final checks = PlanChecks(
      runner: const SliceCheckRunner(),
      repository: r'C:\repo',
      verify: () async => true,
    );
    final commit = AtomicCommitUnit(
      summary: 'fix parser edge case',
      branchName: 'main',
      changedFiles: const ['lib/parser.dart'],
      additions: 3,
    );
    String? prepared;

    await tester.pumpWidget(ReviewComposer(
      prepare: (question) => prepared = question,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final question = await showDialog<String>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => PlanReview(
                    commits: [commit],
                    membership: {commit.id: const []},
                    repository: r'C:\repo',
                    verify: () async => true,
                    checks: checks,
                    retryTargets: const {},
                    unfinishedTargets: const {},
                    policy: const GuardrailPolicy(),
                    omittedFiles: const [],
                    canAsk: true,
                  ),
                );
                if (question != null) {
                  ReviewComposer.of(context)!.prepare(question);
                }
              },
              child: const Text('Open local review'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open local review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prepare agent review'));
    await tester.pumpAndSettle();

    expect(prepared, isNotNull);
    expect(prepared, contains('feat: fix parser edge case'));
    expect(prepared, contains('lib/parser.dart'));
    expect(prepared, contains('current working-tree diff'));
    expect(prepared, contains('attach a reviewed working-changes diff'));
    expect(prepared, contains('Do not edit files, run commands, stage'));
    checks.dispose();
  });
}
