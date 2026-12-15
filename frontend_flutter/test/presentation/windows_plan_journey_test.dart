import 'dart:async';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/usecases/review_changes.dart';
import 'package:otto_frontend/domain/usecases/workspace_review_request.dart';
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
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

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
    String instructions = 'Group parser tests',
    bool reopened = false,
    String? sessionId,
    LocalPromptSelectedScopeSnapshot? scope,
    ValueChanged<AgentChatLifecycleEvent>? onLifecycleEvent,
    ValueChanged<String?>? onPlanStatus,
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
              initialInstructions: instructions,
              baseBranch: 'main',
              currentBranch: 'feature',
              reopenedPrompt: reopened,
              promptSessionId: sessionId,
              selectedScopeSnapshot: scope,
              onLifecycleEvent: onLifecycleEvent,
              onPlanStatus: onPlanStatus,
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

  testWidgets('rechecks disk after approval before dispatching any commit',
      (tester) async {
    hunk = hunk.copyWith(filePath: 'lib/parser.dart');
    file = FileDiff(filePath: hunk.filePath, hunks: [hunk]);
    proposal = AtomicCommitUnit(
      summary: 'adjust parser',
      branchName: 'main',
      proposedHunks: [ProposalHunkRef(id: hunk.id, filePath: file.filePath)],
    );
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);
    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [
        file.copyWith(hunks: [hunk.copyWith(header: 'edited during approval')]),
      ]);
    };
    await tester.tap(find.text('Commit locally').last);
    await tester.pumpAndSettle();
    expect(find.text('Update your commit plan'), findsOneWidget);
    expect(approveCalls, 0);
  });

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

  test('review only flags new lines and counts context but not deletions', () {
    final findings = reviewAdditions([
      hunk.copyWith(newStart: 42, lines: [
        DiffLine(type: DiffLineType.context, content: 'debugger;'),
        DiffLine(type: DiffLineType.deletion, content: 'debugger;'),
        DiffLine(type: DiffLineType.addition, content: 'debugger;'),
        DiffLine(type: DiffLineType.addition, content: 'test.only("example")'),
        DiffLine(type: DiffLineType.addition, content: '<<<<<<< main'),
        DiffLine(
            type: DiffLineType.addition,
            content: '} catch (_) {}',
            newLineNumber: 60),
        DiffLine(
            type: DiffLineType.addition,
            content: "final fixture = '} catch (_) {}';"),
        DiffLine(type: DiffLineType.addition, content: '// catch (ignored) {}'),
      ])
    ]);
    expect(findings.map((f) => f.line), [43, 44, 45, 60]);
  });

  test('flags language-specific risks and skips comparisons and handled errors', () {
    DiffHunk edit(String path, List<String> lines) => hunk.copyWith(
        filePath: path,
        lines: [for (final content in lines)
          DiffLine(type: DiffLineType.addition, content: content)]);
    final issues = reviewAdditions([
      edit('ui.tsx', ['if (state.ready = true) {', 'if (x === 1)', 'if (f => f)', '// if (x = 1)']),
      edit('model.py', ['def init(cache={}):', 'def init(cache=None):', 'def init(label="x=[]"):']),
      edit('model.dart', ['if (state.ready = true)', '} catch (_) {', '', '}', 'catch (e) {', 'rethrow;', '}']),
    ]);
    expect(issues.map((f) => f.path), ['ui.tsx', 'model.py', 'model.dart']);
    expect(issues.map((f) => f.line), [1, 1, 2]);
  });

  testWidgets('inspects finding context without including code in drafts', (tester) async {
    final edit = hunk.copyWith(lines: [
      DiffLine(type: DiffLineType.context, content: 'privateExample();'),
      DiffLine(type: DiffLineType.addition, content: '} catch (_) {'),
      DiffLine(type: DiffLineType.addition, content: '}'),
    ]);
    workspace.state = workspace.state.copyWith(
        uncommittedDiffs: [file.copyWith(hunks: [edit])]);
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty catch may hide an error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Handle the error'), findsOneWidget);
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final previews = tester.widgetList<SelectableText>(find.byType(SelectableText))
        .map((widget) => widget.data ?? '');
    expect(previews.any((text) => text.contains('privateExample();') && text.contains('> 2')), isTrue);
    final draft = previews.firstWhere((text) => text.startsWith('# '));
    expect(draft, contains('test/parser_test.dart:2'));
    expect(draft, isNot(contains('privateExample')));
    expect(draft, isNot(contains('catch (_)')));
  });

  test('workflow intent requires a review goal or explicit shortcut', () {
    expect(WorkspaceReviewRequest.matches('/review'), isTrue);
    expect(WorkspaceReviewRequest.matches('Group parser tests'), isFalse);
    expect(
        WorkspaceReviewRequest.matches('Please organise changes and draft PRs'),
        isTrue);
    expect(WorkspaceReviewRequest.matches('Push my changes and draft PRs'),
        isFalse);
  });

  testWidgets(
      'one request groups changes and prepares a local review before checks',
      (tester) async {
    var calls = 0;
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        calls++;
        throw StateError('Tests require an explicit click');
      },
    );
    await tester.pumpWidget(
        app(instructions: WorkspaceReviewRequest.prompt, checkRunner: runner));
    await tester.pumpAndSettle();
    expect(find.text('Review changes and prepare PRs'), findsOneWidget);
    expect(find.text('Run selected checks (1)'), findsOneWidget);
    expect(find.textContaining('test: update parser'), findsWidgets);
    expect(find.text(proposal.conventionalTitle), findsNothing);
    expect(workspace.refreshCalls, 1);
    expect(calls, 0);
    expect(approveCalls, 0);
  });

  testWidgets('Escape leaves review and reorder without approving or applying', (tester) async {
    workspace.state=workspace.state.copyWith(uncommittedDiffs:[
      file,FileDiff(filePath:'docs/readme.md',hunks:[hunk.copyWith(id:'other',filePath:'docs/readme.md')])
    ]);
    await tester.pumpWidget(app(instructions:'/review'));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'),findsNothing);
    await tester.ensureVisible(find.text('Reorder'));
    await tester.tap(find.text('Reorder'));
    await tester.pumpAndSettle();
    expect(find.text('Apply order'),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Apply order'),findsNothing);
    expect(approveCalls,0);
  });

  testWidgets('folder draft includes whole commits only and preserves order',
      (tester) async {
    FileDiff edit(String path) => FileDiff(filePath: path, hunks: [
      hunk.copyWith(id: path, filePath: path),
    ]);
    workspace.state = workspace.state.copyWith(
      guardrailPolicy: const GuardrailPolicy(maxFilesPerCommit: 1),
      uncommittedDiffs: [file, edit('test/z_test.dart'), edit('other/a.dart')],
    );
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Entire plan'));
    await tester.tap(find.text('Entire plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('test · 2 commits').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final draft = tester.widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true).data!;
    expect(draft, startsWith('# Changes in `test`'));
    expect(draft, contains('test/parser_test.dart'));
    expect(draft.indexOf('test/z_test.dart'), greaterThan(draft.indexOf('test/parser_test.dart')));
    expect(draft, isNot(contains('other/a.dart')));
    expect(approveCalls, 0);
  });

  testWidgets('review discloses excluded binary files and oversized proposals',
      (tester) async {
    workspace.state = workspace.state.copyWith(
      guardrailPolicy: const GuardrailPolicy(maxLocPerCommit: 0),
      uncommittedDiffs: [
        file,
        const FileDiff(filePath: 'asset.png', hunks: [], isBinary: true),
      ],
    );
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 blocked by slicing rules'), findsOneWidget);
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final draft = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    expect(draft, contains('Excluded files without text hunks · asset.png'));
    expect(draft, contains('Commit exceeds LOC threshold'));
    await tester.ensureVisible(find.textContaining('1 blocked by slicing rules'));
    await tester.tap(find.textContaining('1 blocked by slicing rules'));
    await tester.pumpAndSettle();
    expect(find.text('asset.png'), findsOneWidget);
    expect(find.text('No text hunks to review'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets(
      'background run survives closing review and reopens without rerunning',
      (tester) async {
    final pending = Completer<SliceCheckResult>();
    var calls = 0;
    final statuses = <String?>[];
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) {
        calls++;
        return pending.future;
      },
    );
    await tester.pumpWidget(app(instructions: '/review', onPlanStatus: statuses.add, checkRunner: runner));
    await tester.pumpAndSettle();
    final run = find.text('Run selected checks (1)');
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pump();
    await tester.tap(find.text('Continue in background'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Checking the working tree…'), findsOneWidget);
    expect(statuses.last, 'Checking the working tree…');
    pending.complete(SliceCheckResult(
        status: SliceCheckStatus.passed,
        summary: 'Parser passed',
        command: 'flutter test test/parser_test.dart',
        output: 'ok',
        checkedFiles: [file.filePath]));
    await tester.pumpAndSettle();
    expect(find.text('Working tree · Parser passed'), findsOneWidget);
    await tester.tap(find.text('Check details'));
    await tester.pumpAndSettle();
    expect(find.text('Parser passed'), findsOneWidget);
    expect(statuses.last, 'Parser passed');
    expect(calls, 1);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    workspace.state = workspace.state.copyWith(verifiedBranch: 'different');
    await tester.pumpAndSettle();
    expect(find.text('Working tree · Parser passed'), findsNothing);
    expect(statuses.last, 'Working tree changed. Review the plan again.');
    expect(approveCalls, 0);
  });

  testWidgets('partial plan checks never authorize an uncovered test file',
      (tester) async {
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async =>
          const SliceCheckResult(
              status: SliceCheckStatus.passed,
              summary: 'Different test passed',
              command: 'flutter test test/other_test.dart',
              output: 'ok',
              checkedFiles: ['test/other_test.dart']),
    );
    await tester.pumpWidget(app(checkRunner: runner));
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review and draft PRs'));
    await tester.pumpAndSettle();
    final run = find.text('Run selected checks (1)');
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select this slice'));
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Commit locally'));
    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();
    expect(find.text('Test results unavailable'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets('plan review verifies checks and rejects a stale draft',
      (tester) async {
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        expect(changedFiles, [file.filePath]);
        return SliceCheckResult(
            status: SliceCheckStatus.passed,
            summary: '1 test passed',
            command: 'flutter test test/parser_test.dart',
            output: 'private log',
            checkedFiles: changedFiles);
      },
    );
    await tester.pumpWidget(app(checkRunner: runner));
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review and draft PRs'));
    await tester.pumpAndSettle();
    final run = find.text('Run selected checks (1)');
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.text('1 test passed'), findsOneWidget);
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final draft = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((t) => t.data?.startsWith('# ') == true)
        .data!;
    expect(draft, contains('passed · 1 test passed'));
    expect(draft, isNot(contains('private log')));
    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(verifiedBranch: 'different');
    };
    await tester.tap(find.text('Copy draft'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not verify this plan'), findsOneWidget);
    expect(approveCalls, 0);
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

  testWidgets('live grouping pairs tests locally and waits for idle edits',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    expect(find.text('test: update parser'), findsOneWidget);
    final source = DiffHunk(
      id: 'parser-source',
      filePath: 'lib/parser.dart',
      oldStart: 1,
      oldLines: 0,
      newStart: 1,
      newLines: 1,
      header: 'parser',
      lines: [
        DiffLine(type: DiffLineType.addition, content: 'class Parser {}'),
      ],
    );
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file,
      FileDiff(filePath: source.filePath, hunks: [source]),
    ]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Update your commit plan'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('chore: update parser'), findsOneWidget);
    expect(find.text('test: update parser'), findsNothing);
    expect(workspace.refreshCalls, 0);
    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    };
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(workspace.refreshCalls, 1);
    expect(find.text('test: update parser'), findsOneWidget);
    await tester.tap(find.text('Live local grouping'));
    await tester.pump(const Duration(seconds: 10));
    expect(workspace.refreshCalls, 1);
    expect(approveCalls, 0);
  });

  testWidgets('proposal order can be cancelled or applied to the draft',
      (tester) async {
    const path = 'docs/usage.md';
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file,
      FileDiff(
          filePath: path, hunks: [hunk.copyWith(id: 'usage', filePath: path)]),
    ]);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    for (final confirm in [false, true]) {
      await tester.tap(find.text('Reorder'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move proposal 2 up'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(confirm ? 'Apply order' : 'Cancel'));
      await tester.pumpAndSettle();
      final parser = tester.getTopLeft(find.text('test: update parser')).dy;
      final usage = tester.getTopLeft(find.text('chore: update usage')).dy;
      expect(usage < parser, confirm);
    }
    await tester.tap(find.text('Review and draft PRs'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final preview = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((t) => t.data?.startsWith('# ') == true)
        .data!;
    expect(preview.indexOf('update usage'),
        lessThan(preview.indexOf('update parser')));
    expect(approveCalls, 0);
  });

  testWidgets('review pauses regrouping until explicitly resumed locally',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('test: update parser'));
    await tester.pumpAndSettle();
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file.copyWith(hunks: [hunk.copyWith(header: 'new edit')]),
    ]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Update your commit plan'), findsOneWidget);
    await tester.ensureVisible(find.text('Regroup locally'));
    await tester.tap(find.text('Regroup locally'));
    await tester.pumpAndSettle();
    expect(find.text('test: update parser'), findsOneWidget);
    expect(find.text('Update your commit plan'), findsNothing);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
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
    expect(find.text('Update your commit plan'), findsOneWidget);
    expect(find.text('changed'), findsOneWidget);
    expect(find.text('Review changed files'), findsOneWidget);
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
