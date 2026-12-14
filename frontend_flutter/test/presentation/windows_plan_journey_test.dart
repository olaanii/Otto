import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/llm_provider_config.dart';
import 'package:otto_frontend/domain/repositories/i_llm_repository.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_plan_journey.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _LlmRepository implements ILlmRepository {
  _LlmRepository(this.proposals);

  final List<AtomicCommitUnit> proposals;

  @override
  Future<List<LlmProviderConfig>> getProviders() async => const [];

  @override
  Future<List<AtomicCommitUnit>> refineStackWithAi({
    required List<FileDiff> diffs,
    required LlmProviderConfig provider,
    String? additionalContext,
    String? baseBranch,
  }) async =>
      proposals;

  @override
  Future<({String summary, String description, String type, String? scope})>
      generateConventionalCommit({
    required List<DiffHunk> hunks,
    required LlmProviderConfig provider,
  }) async =>
          (summary: 'summary', description: '', type: 'feat', scope: null);
}

class _Workspace extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  _Workspace(super.initial);

  VoidCallback? beforeRefresh;
  int refreshCalls = 0;

  @override
  bool applySplit(WorkspaceState before, String sourceId, List<AtomicCommitUnit> parts) => false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async {
    refreshCalls++;
    beforeRefresh?.call();
  }

  @override
  void selectCommit(String? id) => state = state.copyWith(selectedCommitId: id);

  @override
  void updateGuardrailPolicy(GuardrailPolicy policy) =>
      state = state.copyWith(guardrailPolicy: policy);

  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
  }) async =>
      null;

  @override
  Future<bool> pushStack() async => true;
}

class _FakeSliceCheckRunner extends SliceCheckRunner {
  _FakeSliceCheckRunner(this.runChecks);

  final Future<SliceCheckResult> Function({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) runChecks;

  @override
  Future<SliceCheckResult> run({
    required String repositoryPath,
    required List<String> changedFiles,
    SliceCheckCancellation? cancellation,
  }) =>
      runChecks(
        repositoryPath: repositoryPath,
        changedFiles: changedFiles,
        cancellation: cancellation,
      );
}

void main() {
  registerDesignFonts();
  late DiffHunk hunk;
  late FileDiff file;
  late AtomicCommitUnit proposal;
  List<AtomicCommitUnit> additionalProposals = const [];
  late _Workspace workspace;
  var approveCalls = 0;
  var keepWorkingCalls = 0;
  var reviewRulesCalls = 0;
  var backToStackCalls = 0;
  LocalPromptSelectedScopeSnapshot? savedScope;

  setUp(() {
    hunk = DiffHunk(
      id: 'hunk-parser-test',
      filePath: 'test/parser_test.dart',
      oldStart: 1,
      oldLines: 0,
      newStart: 1,
      newLines: 1,
      header: 'test parser',
      lines: [
        DiffLine(type: DiffLineType.addition, content: 'test("parser", () {});')
      ],
    );
    file = FileDiff(filePath: hunk.filePath, hunks: [hunk]);
    proposal = AtomicCommitUnit(
      id: 'slice-parser-test',
      summary: 'cover parser behavior',
      type: 'feat',
      branchName: 'feature/parser-test',
      proposedHunks: [ProposalHunkRef(id: hunk.id, filePath: hunk.filePath)],
    );
    workspace = _Workspace(WorkspaceState(
      repositoryPath: '.',
      repositoryName: 'Otto',
      currentBranch: 'main',
      uncommittedDiffs: [file],
    ));
    approveCalls = 0;
    keepWorkingCalls = 0;
    reviewRulesCalls = 0;
    backToStackCalls = 0;
    savedScope = null;
    additionalProposals = const [];
  });

  Widget app({
    bool reopened = false,
    String? sessionId,
    LocalPromptSelectedScopeSnapshot? scope,
    ValueChanged<AgentChatLifecycleEvent>? onLifecycleEvent,
    SliceCheckRunner? checkRunner,
    Key? key,
  }) =>
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith((ref) => workspace),
          llmRepositoryProvider.overrideWithValue(
              _LlmRepository([proposal, ...additionalProposals])),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: !captureDesigns,
          theme: ThemeData(
              brightness: captureDesigns ? Brightness.dark : Brightness.light,
              splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: WindowsPlanJourney(
              key: key,
              repositoryPath: '.',
              initialInstructions: 'Group parser tests',
              baseBranch: 'main',
              currentBranch: 'feature',
              reopenedPrompt: reopened,
              promptSessionId: sessionId,
              selectedScopeSnapshot: scope,
              onLifecycleEvent: onLifecycleEvent,
              checkRunner: checkRunner ?? const SliceCheckRunner(),
              onBackToStack: () => backToStackCalls++,
              onSelectedScopeChanged: (snapshot) => savedScope = snapshot,
              onKeepWorking: () => keepWorkingCalls++,
              onReviewSlicingRules: () => reviewRulesCalls++,
              onApproveCommit: ({required commit, required hunks}) async {
                approveCalls++;
                return commit;
              },
            ),
          ),
        ),
      );

  Future<void> proposeAndSelect(WidgetTester tester) async {
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    expect(find.textContaining(hunk.filePath), findsWidgets);
    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(find.text('Commit locally'), findsOneWidget);
  }

  testWidgets('requires checks for an included test file before commit',
      (tester) async {
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);

    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();

    expect(find.text('Test results unavailable'), findsOneWidget);
    expect(
        find.text('No test run linked to selected slice #1'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets('reports actual analysis lifecycle output to the Otto transcript',
      (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    await tester.pumpWidget(app(onLifecycleEvent: events.add));
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();

    expect(events.map((event) => event.kind), [
      AgentChatLifecycleKind.analysisStarted,
      AgentChatLifecycleKind.analysisCompleted,
    ]);
    expect(events.last.message.text, contains(proposal.conventionalTitle));
    expect(events.last.selectedScopeSnapshot, isNull);

    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(events.last.kind, AgentChatLifecycleKind.scopeSelected);
    expect(events.last.message.text, contains(proposal.conventionalTitle));
    expect(events.last.selectedScopeSnapshot?.sliceId, proposal.id);
    expect(events.last.selectedScopeSnapshot?.hunkFingerprints, hasLength(1));
  });

  testWidgets('offers the named default-grouping path', (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    await tester.pumpWidget(app(onLifecycleEvent: events.add));
    expect(find.text('Use default grouping'), findsOneWidget);
    await tester.tap(find.text('Use default grouping'));
    await tester.pumpAndSettle();
    expect(events.first.kind, AgentChatLifecycleKind.analysisStarted);
    expect(events.first.message.text, contains('default grouping'));
  });

  testWidgets('records actual failed selected-slice check details',
      (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    var runCount = 0;
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        runCount++;
        return SliceCheckResult(
          status:
              runCount == 1 ? SliceCheckStatus.failed : SliceCheckStatus.passed,
          summary: runCount == 1 ? '1 test failed' : '1 test passed',
          command: 'flutter test test/parser_test.dart',
          output: runCount == 1 ? 'Expected true' : 'All tests passed',
          checkedFiles: changedFiles,
          exitCode: runCount == 1 ? 1 : 0,
        );
      },
    );
    await tester
        .pumpWidget(app(onLifecycleEvent: events.add, checkRunner: runner));
    await proposeAndSelect(tester);
    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Run checks'));
    await tester.tap(find.text('Run checks'));
    await tester.pumpAndSettle();

    expect(
      events.map((event) => event.kind),
      containsAllInOrder([
        AgentChatLifecycleKind.checksStarted,
        AgentChatLifecycleKind.checksCompleted,
      ]),
    );
    expect(events.last.message.text, contains('failed: 1 test failed'));
    expect(events.last.message.text,
        contains('flutter test test/parser_test.dart'));
    expect(events.last.message.text, contains('test/parser_test.dart'));
    expect(find.text('Inspect changes'), findsOneWidget);
    expect(find.text('Fix and rerun'), findsNothing);
    expect(find.text('View test output'), findsOneWidget);
    expect(runCount, 1);
    await tester.tap(find.text('View test output'));
    await tester.pumpAndSettle();
    final testOutputDialog = find.byType(AlertDialog);
    expect(
        find.descendant(
            of: testOutputDialog, matching: find.text('Test targets')),
        findsOneWidget);
    expect(
      find.descendant(
          of: testOutputDialog, matching: find.text('test/parser_test.dart')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: testOutputDialog, matching: find.text('Expected true')),
      findsOneWidget,
    );
    await tester.tap(
        find.descendant(of: testOutputDialog, matching: find.text('Close')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Inspect changes'));
    await tester.tap(find.text('Inspect changes'));
    await tester.pumpAndSettle();
    expect(keepWorkingCalls, 1);
    expect(runCount, 1);
    expect(find.text('1 test failed'), findsOneWidget);
    expect(find.text('Retry checks'), findsOneWidget);
    await captureDesign(tester, '06');

    await tester.ensureVisible(find.text('Retry checks'));
    await tester.tap(find.text('Retry checks'));
    await tester.pumpAndSettle();
    expect(runCount, 2);
    expect(events.last.kind, AgentChatLifecycleKind.checksCompleted);
    expect(events.last.message.text, contains('passed: 1 test passed'));
    expect(find.text('Review slice'), findsOneWidget);
    expect(find.text('Back to stack'), findsOneWidget);
    await tester.tap(find.text('Back to stack'));
    expect(backToStackCalls, 1);
  });

  testWidgets('records a stopped check after the user cancels it',
      (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        await cancellation!.whenCancelled;
        return SliceCheckResult(
          status: SliceCheckStatus.stopped,
          summary: 'Stopped by the user.',
          command: 'flutter test test/parser_test.dart',
          output: '',
          checkedFiles: changedFiles,
        );
      },
    );
    await tester
        .pumpWidget(app(onLifecycleEvent: events.add, checkRunner: runner));
    await proposeAndSelect(tester);
    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Run checks'));
    await tester.tap(find.text('Run checks'));
    await tester.pump();
    await tester.tap(find.text('Stop checks'));
    await tester.pumpAndSettle();

    expect(events.last.kind, AgentChatLifecycleKind.checksStopped);
    expect(events.last.message.text, contains('stopped: Stopped by the user'));
  });

  testWidgets(
      'LOC limit opens instruction editor and cancel restores violation',
      (tester) async {
    workspace.updateGuardrailPolicy(const GuardrailPolicy(
      maxLocPerCommit: 0,
    ));
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);

    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();

    expect(find.text('1 / 0 changed lines'), findsOneWidget);
    expect(find.textContaining('1 line over the limit'), findsOneWidget);
    expect(find.text('Edit slicing instructions'), findsOneWidget);
    if (captureDesigns)
      await tester.ensureVisible(find.text('Edit slicing instructions'));
    await captureDesign(tester, '15');
    expect(approveCalls, 0);
    await tester.ensureVisible(find.text('Edit slicing instructions'));
    await tester.tap(find.text('Edit slicing instructions'));
    await tester.pumpAndSettle();
    expect(find.text('Refine with AI'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(proposal.conventionalTitle), findsOneWidget);
    expect(find.text('1 / 0 changed lines'), findsOneWidget);
    expect(find.text('1 line over the limit'), findsOneWidget);
    expect(find.text('Edit slicing instructions'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets('file limit links to changed files and slicing rules',
      (tester) async {
    workspace
        .updateGuardrailPolicy(const GuardrailPolicy(maxFilesPerCommit: 0));
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);

    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();

    expect(find.textContaining('file over the limit'), findsOneWidget);
    expect(find.text('Review changed files'), findsOneWidget);
    expect(find.text('Review slicing rules'), findsOneWidget);
    expect(approveCalls, 0);
    await tester.ensureVisible(find.text('Review changed files'));
    await tester.tap(find.text('Review changed files'));
    expect(keepWorkingCalls, 1);
    await tester.ensureVisible(find.text('Review slicing rules'));
    await tester.tap(find.text('Review slicing rules'));
    expect(reviewRulesCalls, 1);
  });

  testWidgets('refreshes and blocks checks when the working snapshot changed',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();

    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(verifiedBranch: 'changed');
    };
    await tester.ensureVisible(find.text('Run checks'));
    await tester.tap(find.text('Run checks'));
    await tester.pumpAndSettle();

    expect(find.textContaining('working tree changed'), findsOneWidget);
    expect(find.text('Run checks'), findsNothing);
    expect(find.text('Commit locally'), findsNothing);
    expect(approveCalls, 0);
  });

  testWidgets('reopen restores selected scope after exact fresh hunk match',
      (tester) async {
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);
    expect(savedScope, isNotNull);
    expect(savedScope!.sliceId, proposal.id);
    expect(savedScope!.hunkFingerprints, hasLength(1));

    final refreshedState = workspace.state;
    await tester.pumpWidget(const SizedBox.shrink());
    workspace = _Workspace(refreshedState);
    await tester.pumpWidget(app(
      reopened: true,
      scope: savedScope,
      key: const ValueKey('reopened-plan'),
    ));
    await tester.pumpAndSettle();

    expect(
        find.text(
            'Prompt reopened. Otto verifies the repository and saved scope before analysis; the previous agent conversation is not restored.'),
        findsOneWidget);
    expect(find.text('SELECTED'), findsOneWidget);
    expect(find.textContaining('1 file ·'), findsOneWidget);
    await captureDesign(tester, '03');
    expect(find.text(proposal.conventionalTitle), findsOneWidget);
    expect(savedScope!.hunkFingerprints, hasLength(1));
  });

  testWidgets('different reopened thread refreshes even with same prompt',
      (tester) async {
    await tester.pumpWidget(app(sessionId: 'thread-one'));
    await tester.pumpWidget(app(
      reopened: true,
      sessionId: 'thread-two',
    ));
    await tester.pumpAndSettle();

    // Reopen verifies the saved snapshot before running. The LLM provider also
    // refreshes after analysis to detect edits made while it was running.
    expect(workspace.refreshCalls, 2);
    expect(find.textContaining('Prompt reopened.'), findsOneWidget);
  });

  testWidgets('reopen with changed fresh snapshot requires re-analysis',
      (tester) async {
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);
    final staleScope = savedScope!;
    final refreshedState = workspace.state;

    await tester.pumpWidget(const SizedBox.shrink());
    workspace = _Workspace(refreshedState);
    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(verifiedBranch: 'changed');
    };
    await tester.pumpWidget(app(
      reopened: true,
      scope: staleScope,
      key: const ValueKey('stale-reopened-plan'),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('working tree changed'), findsOneWidget);
    expect(find.text('SELECTED'), findsNothing);
    expect(find.text(proposal.conventionalTitle), findsNothing);
    expect(find.text('Refine with AI'), findsOneWidget);
  });

  testWidgets('reopen refuses a different analyzed hunk set', (tester) async {
    final otherHunk = DiffHunk(
      id: 'hunk-other',
      filePath: file.filePath,
      oldStart: 12,
      oldLines: 0,
      newStart: 12,
      newLines: 1,
      header: 'other test',
      lines: [
        DiffLine(type: DiffLineType.addition, content: 'test("other", () {});')
      ],
    );
    file = file.copyWith(hunks: [hunk, otherHunk]);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    additionalProposals = [
      AtomicCommitUnit(
        id: 'slice-other',
        summary: 'cover other behavior',
        type: 'test',
        branchName: 'feature/parser-test',
        proposedHunks: [
          ProposalHunkRef(id: otherHunk.id, filePath: otherHunk.filePath),
        ],
      ),
    ];

    await tester.pumpWidget(app());
    await proposeAndSelect(tester);
    final staleScope = savedScope!;
    final reopenedState = workspace.state;

    await tester.pumpWidget(const SizedBox.shrink());
    workspace = _Workspace(reopenedState);
    proposal = proposal.copyWith(proposedHunks: [
      ProposalHunkRef(id: hunk.id, filePath: hunk.filePath),
      ProposalHunkRef(id: otherHunk.id, filePath: otherHunk.filePath),
    ]);
    additionalProposals = const [];
    await tester.pumpWidget(app(
      reopened: true,
      scope: staleScope,
      key: const ValueKey('changed-scope-plan'),
    ));
    await tester.pumpAndSettle();

    expect(
        find.text(
            'The saved slice no longer matches the analyzed hunks. Review the current changes and analyze again before selecting a slice.'),
        findsOneWidget);
    expect(find.text('SELECTED'), findsNothing);
    expect(find.text('Refine with AI'), findsOneWidget);
  });

  testWidgets('invalid commit prefix keeps proposal and opens message repair',
      (tester) async {
    proposal = proposal.copyWith(type: 'invalid');
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);

    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a conventional commit prefix'), findsOneWidget);
    expect(find.text(proposal.conventionalTitle), findsOneWidget);

    await tester.ensureVisible(find.text('Edit message').first);
    await tester.tap(find.text('Edit message').first);
    await tester.pumpAndSettle();
    expect(find.text('EDIT COMMIT MESSAGE'), findsOneWidget);
    expect(find.text('Save message'), findsOneWidget);

    await tester.ensureVisible(find.text('Save message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save message'));
    await tester.pumpAndSettle();
    expect(find.text('feat: cover parser behavior'), findsOneWidget);
    await tester.ensureVisible(find.text('Select this slice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();
    expect(find.text('Test results unavailable'), findsOneWidget);
    expect(approveCalls, 0);
  });
}
