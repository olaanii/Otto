import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';
import 'package:otto_frontend/core/platform/slice_check_runner.dart';
import 'package:otto_frontend/core/platform/related_tests.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/usecases/review_changes.dart';
import 'package:otto_frontend/domain/usecases/workspace_review_request.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/llm_provider_config.dart';
import 'package:otto_frontend/domain/models/ide_agent_profile.dart';
import 'package:otto_frontend/domain/repositories/i_llm_repository.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_plan_journey.dart';
import 'package:otto_frontend/presentation/platform/windows/plan_checks.dart';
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
  String get activeRepositoryPath => state.repositoryPath;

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
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async =>
      state = state.copyWith(guardrailPolicy: policy);

  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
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
  test('workspace snapshot changes when a file changes binary classification',
      () {
    WorkspaceState snapshot({required bool isBinary}) => WorkspaceState(
          repositoryPath: r'C:\\repo',
          uncommittedDiffs: [
            FileDiff(
              filePath: 'assets/payload',
              isNew: true,
              isBinary: isBinary,
              hunks: const [],
            ),
          ],
        );

    expect(
      workingSnapshotSignature(snapshot(isBinary: true)),
      isNot(workingSnapshotSignature(snapshot(isBinary: false))),
    );
  });

  test('workspace snapshot changes when a file mode changes', () {
    WorkspaceState snapshot({required String mode}) => WorkspaceState(
          repositoryPath: r'C:\repo',
          uncommittedDiffs: [
            FileDiff(
              filePath: 'scripts/run.sh',
              oldMode: '100644',
              newMode: mode,
              hunks: const [],
            ),
          ],
        );

    expect(
      workingSnapshotSignature(snapshot(mode: '100755')),
      isNot(workingSnapshotSignature(snapshot(mode: '100644'))),
    );
  });

  test('workspace snapshot changes when binary content changes', () {
    WorkspaceState snapshot({required String contentHash}) => WorkspaceState(
          repositoryPath: r'C:\repo',
          uncommittedDiffs: [
            FileDiff(
              filePath: 'assets/payload',
              isBinary: true,
              contentHash: contentHash,
              hunks: const [],
            ),
          ],
        );

    expect(
      workingSnapshotSignature(snapshot(contentHash: 'before')),
      isNot(workingSnapshotSignature(snapshot(contentHash: 'after'))),
    );
  });

  test('Workspace keeps unrelated chat out of commit planning', () {
    for (final text in ['h\ni', 'Café 東京', 'Why did this commit fail?']) {
      expect(WorkspaceReviewRequest.isPlanningInstruction(text), isFalse);
    }
    for (final text in [
      'Group by feature',
      '/review',
      WorkspaceReviewRequest.prompt
    ]) {
      expect(WorkspaceReviewRequest.isPlanningInstruction(text), isTrue);
    }
  });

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
    String repositoryPath = '.',
    int reviewRevision = 0,
    bool reopened = false,
    String? sessionId,
    LocalPromptSelectedScopeSnapshot? scope,
    ValueChanged<AgentChatLifecycleEvent>? onLifecycleEvent,
    ValueChanged<String?>? onPlanStatus,
    PlanChecks? Function(String repository, String snapshot)?
        restoreBackgroundChecks,
    void Function(String repository, String snapshot, PlanChecks checks)?
        retainBackgroundChecks,
    void Function(String repository, String snapshot, PlanChecks checks)?
        discardBackgroundChecks,
    SliceCheckRunner? checkRunner,
    Future<void> Function()? onReviewSlicingRules,
    VoidCallback? onApproved,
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
              repositoryPath: repositoryPath,
              initialInstructions: instructions,
              reviewRevision: reviewRevision,
              baseBranch: 'main',
              currentBranch: 'feature',
              reopenedPrompt: reopened,
              promptSessionId: sessionId,
              selectedScopeSnapshot: scope,
              onLifecycleEvent: onLifecycleEvent,
              onPlanStatus: onPlanStatus,
              restoreBackgroundChecks: restoreBackgroundChecks,
              retainBackgroundChecks: retainBackgroundChecks,
              discardBackgroundChecks: discardBackgroundChecks,
              checkRunner: checkRunner ?? const SliceCheckRunner(),
              onBackToStack: () => backToStackCalls++,
              onSelectedScopeChanged: (snapshot) => savedScope = snapshot,
              onKeepWorking: () => keepWorkingCalls++,
              onReviewSlicingRules:
                  onReviewSlicingRules ?? () async => reviewRulesCalls++,
              onApproveCommit: ({required commit, required hunks}) async {
                approveCalls++;
                onApproved?.call();
                return commit;
              },
            ),
          ),
        ),
      );

  Future<void> proposeAndSelect(WidgetTester tester) async {
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show file paths').first);
    await tester.pumpAndSettle();
    expect(find.textContaining(hunk.filePath), findsWidgets);
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(find.text('Commit locally'), findsOneWidget);
  }

  testWidgets('compact preview keeps every file and selects all hunks',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      FileDiff(filePath: 'lib/a.dart', hunks: [
        for (var i = 0; i < 5; i++)
          hunk.copyWith(id: 'a$i', filePath: 'lib/a.dart', newStart: i * 20 + 1)
      ]),
      FileDiff(filePath: 'lib/b.dart', hunks: [
        hunk.copyWith(id: 'b', filePath: 'lib/b.dart'),
      ]),
    ]);
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('chore: update a, b'));
    await tester.pumpAndSettle();
    expect(find.text('lib/a.dart'), findsOneWidget);
    expect(find.text('lib/b.dart'), findsOneWidget);
    expect(find.text('View all 6 hunks'), findsOneWidget);
    await tester.ensureVisible(find.text('Select this slice'));
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(savedScope!.hunkFingerprints, hasLength(6));
  });

  testWidgets('incomplete AI grouping falls back to a complete local proposal',
      (tester) async {
    final secondHunk = hunk.copyWith(
      id: 'hunk-parser-test-second',
      newStart: 20,
      header: 'second parser case',
      lines: [
        DiffLine(
            type: DiffLineType.addition, content: 'test("second", () {});'),
      ],
    );
    workspace.state = workspace.state.copyWith(
      uncommittedDiffs: [
        file.copyWith(hunks: [hunk, secondHunk])
      ],
    );
    // The AI response covers only the first of two submitted hunks.
    await tester.pumpWidget(app());
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();

    expect(find.text('1 commit slice proposed'), findsOneWidget);
    expect(find.textContaining('complete local grouping'), findsOneWidget);
    // The local proposal count includes both one-line submitted hunks.
    expect(find.text('+2'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets('search opens an offscreen slice and keeps its actions visible',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      for (var i = 0; i < 30; i++)
        FileDiff(filePath: 'module$i/readme.md', hunks: [
          hunk.copyWith(id: 'edit$i', filePath: 'module$i/readme.md')
        ])
    ]);
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    expect(find.text('Review and draft PRs').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Find slice'));
    await tester.tap(find.text('Find slice'));
    await tester.pumpAndSettle();
    final search = find.byType(TextField).last;
    expect(
        tester
            .widget<EditableText>(find.descendant(
                of: search, matching: find.byType(EditableText)))
            .focusNode
            .hasFocus,
        isTrue);
    await tester.enterText(search, 'missing');
    await tester.pumpAndSettle();
    expect(find.text('No matching slices'), findsOneWidget);
    await tester.enterText(search, 'readme');
    await tester.pumpAndSettle();
    for (var i = 0; i < 11; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('module10/readme.md').hitTestable(), findsOneWidget);
    await tester.enterText(search, r'MODULE9\readme');
    await tester.pumpAndSettle();
    expect(find.text('1 of 30'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('module9/readme.md'), findsWidgets);
    await tester.tap(find.text('Next slice'));
    await tester.pumpAndSettle();
    expect(find.text('module10/readme.md'), findsOneWidget);
    expect(find.text('Inspect slice 11 of 30'), findsOneWidget);
    await tester.tap(find.text('Previous slice'));
    await tester.pumpAndSettle();
    expect(find.text('module9/readme.md'), findsOneWidget);
    await tester.ensureVisible(find.text('Select this slice'));
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(find.text('Commit locally').hitTestable(), findsOneWidget);
    expect(find.text('23 more slices'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(850, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(
        find.text('30 commit slices proposed').hitTestable(), findsOneWidget);
    expect(find.text('Live local grouping').hitTestable(), findsOneWidget);
    expect(find.text('Commit locally').hitTestable(), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'a long plan keeps review by its selected slice and shows every changed line',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      for (var i = 0; i < 30; i++)
        FileDiff(filePath: 'feature$i/guide.md', hunks: [
          hunk.copyWith(id: 'edit$i', filePath: 'feature$i/guide.md', lines: [
            for (var j = 1; j <= 6; j++)
              DiffLine(
                  type: DiffLineType.addition, content: 'item $i change $j')
          ])
        ])
    ]);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    expect(find.text('24 more slices'), findsOneWidget);
    await tester.tap(find.byTooltip('Show file paths').first);
    await tester.pumpAndSettle();
    expect(find.text('feature0/guide.md'), findsOneWidget);
    await tester.tap(find.byTooltip('chore: update feature0/guide').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select this slice'));
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(find.text('Commit locally').hitTestable(), findsOneWidget);
    await tester.tap(find.text('View full diff'));
    await tester.pumpAndSettle();
    expect(find.text('+ item 0 change 6'), findsOneWidget);
    expect(find.text('+ item 1 change 6'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Commit locally').hitTestable(), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
    expect(find.text('Review local commit'), findsOneWidget);
    expect(find.text('Commit branch · main'), findsOneWidget);
    expect(find.text('No checks recorded for this slice.'), findsOneWidget);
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

  testWidgets('IDE saves retire the open approval even after an undo',
      (tester) async {
    const path = 'docs/guide.md';
    final edit =
        FileDiff(filePath: path, hunks: [hunk.copyWith(filePath: path)]);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [edit]);
    await tester.pumpWidget(app());
    for (final label in [
      'Live local grouping',
      'guide',
      'Select this slice',
      'Commit locally'
    ]) {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(find.text('Review local commit'), findsOneWidget);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
    await tester.pumpAndSettle();
    expect(find.text('Commit locally'), findsNothing);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [edit]);
    await tester.pumpAndSettle();
    expect(find.textContaining('can no longer be verified'), findsOneWidget);
    await tester.tap(find.text('Back to plan'));
    await tester.pumpAndSettle();
    expect(find.text('Review local commit'), findsNothing);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'live approval shows the checkout, allows escape, then watches the next edit',
      (tester) async {
    const path = 'docs/guide.md';
    final edit =
        FileDiff(filePath: path, hunks: [hunk.copyWith(filePath: path)]);
    workspace.state = workspace.state.copyWith(
        currentBranch: 'work',
        verifiedBranch: 'work',
        uncommittedDiffs: [edit]);
    await tester.pumpWidget(app(onApproved: () {
      workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
    }));
    Future<void> click(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await click('Live local grouping');
    await click('guide');
    await click('Select this slice');
    await click('Commit locally');
    expect(find.text('Commit branch · work'), findsOneWidget);
    expect(find.text('Planning base · main'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(approveCalls, 0);
    await click('Commit locally');
    await click('Commit locally');
    expect(approveCalls, 1);
    expect(keepWorkingCalls, 0);
    expect(find.text('Watching for changes'), findsOneWidget);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byTooltip('test: update parser'), findsOneWidget);
    expect(find.text('Commit locally'), findsNothing);
    expect(approveCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live regroup publishes a background update for saved edits',
      (tester) async {
    final statuses = <String?>[];
    final lifecycle = <AgentChatLifecycleEvent>[];
    await tester.pumpWidget(app(
      instructions: '/watch',
      onPlanStatus: statuses.add,
      onLifecycleEvent: lifecycle.add,
    ));
    await tester.pumpAndSettle();
    expect(statuses.last, 'Grouping updated · 1 slice ready to review.');
    expect(lifecycle, isEmpty);

    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file.copyWith(hunks: [hunk.copyWith(header: 'saved from IDE')]),
    ]);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    expect(statuses.length, greaterThan(1));
    expect(statuses.last, 'Grouping updated · 1 slice ready to review.');
    final liveUpdate = lifecycle.last;
    expect(liveUpdate.kind, AgentChatLifecycleKind.analysisCompleted);
    expect(
        liveUpdate.message.text,
        contains(
            'Live grouping refreshed from the latest working tree (1 changed file): test: update parser'));
    expect(find.text('1 commit slice proposed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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

    await tester.tap(find.byTooltip(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select this slice'));
    await tester.pumpAndSettle();
    expect(events.last.kind, AgentChatLifecycleKind.scopeSelected);
    expect(events.last.message.text, contains(proposal.conventionalTitle));
    expect(events.last.selectedScopeSnapshot?.sliceId, proposal.id);
    expect(events.last.selectedScopeSnapshot?.hunkFingerprints, hasLength(1));
  });

  testWidgets('labels the AI default-grouping path clearly', (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    await tester.pumpWidget(app(onLifecycleEvent: events.add));
    expect(find.text('Use AI grouping defaults'), findsOneWidget);
    await tester.ensureVisible(find.text('Use AI grouping defaults'));
    await tester.tap(find.text('Use AI grouping defaults'));
    await tester.pumpAndSettle();
    expect(find.text('1 commit slice proposed'), findsOneWidget);
    await tester.ensureVisible(find.text('Review and draft PRs'));
    expect(events.first.kind, AgentChatLifecycleKind.analysisStarted);
    expect(
        events.first.message.text,
        contains(
            'selected AI provider and Otto’s default grouping instructions'));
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

  test('flags language-specific risks and skips comparisons and handled errors',
      () {
    DiffHunk edit(String path, List<String> lines) =>
        hunk.copyWith(filePath: path, lines: [
          for (final content in lines)
            DiffLine(type: DiffLineType.addition, content: content)
        ]);
    final issues = reviewAdditions([
      edit('ui.tsx', [
        'if (state.ready = true) {',
        'if (x === 1)',
        'if (f => f)',
        '// if (x = 1)'
      ]),
      edit('model.py', [
        'def init(cache={}):',
        'def init(cache=None):',
        'def init(label="x=[]"):'
      ]),
      edit('model.dart', [
        'if (state.ready = true)',
        '} catch (_) {',
        '',
        '}',
        'catch (e) {',
        'rethrow;',
        '}'
      ]),
    ]);
    expect(issues.map((f) => f.path), ['ui.tsx', 'model.py', 'model.dart']);
    expect(issues.map((f) => f.line), [1, 1, 2]);
  });

  test('flags unawaited Dart loops and Go duration and response mistakes', () {
    final findings = reviewAdditions([
      hunk.copyWith(filePath: 'sync.dart', lines: [
        for (final line in [
          'items.forEach((item) async => save(item));',
          'await state.items.forEach((String x) async {',
          'items.forEach(print);',
          '// items.forEach((x) async {',
          'await Future.forEach(items, (x) async {',
          "print('items.forEach((x) async {');",
        ])
          DiffLine(type: DiffLineType.addition, content: line)
      ]),
      hunk.copyWith(filePath: 'sync.go', lines: [
        DiffLine(
            type: DiffLineType.context, content: 'resp, err := client.Do(req)'),
        for (final line in [
          '// close when done',
          'defer resp.Body.Close()',
          'res, err := http.Get(url)',
          'if err != nil { return err }',
          'defer res.Body.Close()',
          'time.Sleep(1_000)',
          'time.Sleep(5 * time.Second)',
          'time.Sleep(0)',
          '// time.Sleep(100)',
        ])
          DiffLine(type: DiffLineType.addition, content: line)
      ]),
    ]);
    expect(findings.map((f) => f.line), [1, 2, 3, 7]);
    expect(findings[2].context, contains('client.Do(req)'));
    expect(findings[2].label, isNot(contains('client.Do(req)')));
    expect(findings.last.suggestion, contains('time.Millisecond'));
  });

  testWidgets('inspects finding context without including code in drafts',
      (tester) async {
    final edit = hunk.copyWith(lines: [
      DiffLine(type: DiffLineType.context, content: 'privateExample();'),
      DiffLine(type: DiffLineType.addition, content: '} catch (_) {'),
      DiffLine(type: DiffLineType.addition, content: '}'),
    ]);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file.copyWith(hunks: [edit])
    ]);
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty catch may hide an error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Handle the error'), findsOneWidget);
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final previews = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((widget) => widget.data ?? '');
    expect(
        previews.any((text) =>
            text.contains('privateExample();') && text.contains('> 2')),
        isTrue);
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
    expect(find.byTooltip(proposal.conventionalTitle), findsNothing);
    expect(workspace.refreshCalls, 1);
    expect(calls, 0);
    expect(approveCalls, 0);
  });

  testWidgets(
      'repeat review reopens the same plan and preserves test selection',
      (tester) async {
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('test/parser_test.dart').first);
    await tester.tap(find.text('test/parser_test.dart').first);
    await tester.pumpAndSettle();
    expect(find.text('Run selected checks (0)'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(instructions: '/review', reviewRevision: 1));
    await tester.pumpAndSettle();
    expect(find.text('Review changes and prepare PRs'), findsOneWidget);
    expect(find.text('Run selected checks (0)'), findsOneWidget);
    expect(approveCalls, 0);
  });

  testWidgets('live regroup retains exclusions and leaves new tests unchecked',
      (tester) async {
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(instructions: '/watch', reviewRevision: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('test/parser_test.dart').first);
    await tester.pumpAndSettle();
    expect(find.text('Run selected checks (0)'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file,
      file.copyWith(filePath: 'test/new_test.dart', hunks: [
        hunk.copyWith(id: 'new', filePath: 'test/new_test.dart', header: 'new')
      ]),
    ]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(instructions: '/watch', reviewRevision: 2));
    await tester.pumpAndSettle();
    expect(find.text('test/new_test.dart'), findsWidgets);
    expect(find.text('Run selected checks (0)'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Escape leaves review and reorder without approving or applying',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file,
      FileDiff(
          filePath: 'docs/readme.md',
          hunks: [hunk.copyWith(id: 'other', filePath: 'docs/readme.md')])
    ]);
    await tester.pumpWidget(app(instructions: '/review'));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsNothing);
    await tester.ensureVisible(find.text('Reorder'));
    await tester.tap(find.text('Reorder'));
    await tester.pumpAndSettle();
    expect(find.text('Apply order'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Apply order'), findsNothing);
    expect(approveCalls, 0);
  });

  testWidgets(
      '30 files across five features produce paired commits, scoped drafts and checks',
      (tester) async {
    final paths = [
      for (final feature in ['editor', 'history', 'search', 'sync', 'review'])
        for (final name in ['parser', 'format', 'index']) ...[
          'lib/$feature/$name.dart',
          'test/$feature/${name}_test.dart'
        ]
    ];
    workspace.state = workspace.state.copyWith(
      guardrailPolicy: const GuardrailPolicy(maxFilesPerCommit: 2),
      uncommittedDiffs: [
        for (final path in paths.reversed)
          FileDiff(filePath: path, hunks: [
            hunk.copyWith(id: path, filePath: path, lines: [
              DiffLine(
                  type: DiffLineType.addition,
                  content: path == 'lib/editor/parser.dart'
                      ? 'try {} catch (_) {}'
                      : 'normal();')
            ])
          ])
      ],
    );
    var runs = 0;
    final runner = _FakeSliceCheckRunner((
        {required repositoryPath, required changedFiles, cancellation}) async {
      runs++;
      if (runs == 3 || runs == 4) {
        expect(changedFiles.length, runs == 3 ? 1 : 2);
        expect(changedFiles, everyElement(startsWith('test/review/')));
        return SliceCheckResult(
            status: SliceCheckStatus.passed,
            summary: 'Passed',
            command: 'flutter test',
            output: '',
            checkedFiles: changedFiles,
            fileStatuses: {
              for (final path in changedFiles) path: SliceCheckStatus.passed
            });
      }
      if (runs == 2) {
        expect(changedFiles,
            unorderedEquals(paths.where((p) => p.startsWith('test/review/'))));
        return SliceCheckResult(
            status: SliceCheckStatus.failed,
            summary: 'Stopped after failure',
            command: 'flutter test',
            output: 'internal output',
            checkedFiles: [changedFiles.first],
            fileStatuses: {changedFiles.first: SliceCheckStatus.failed});
      }
      expect(changedFiles,
          unorderedEquals(paths.where((p) => p.startsWith('test/'))));
      return SliceCheckResult(
          status: SliceCheckStatus.passed,
          summary: '15 tests passed',
          command: 'flutter test',
          output: 'internal output',
          checkedFiles: changedFiles);
    });
    await tester.pumpWidget(
        app(instructions: WorkspaceReviewRequest.prompt, checkRunner: runner));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('15 proposed commits · 30 files'), findsOneWidget);
    expect(find.text('Empty catch may hide an error'), findsOneWidget);
    expect(runs, 0);
    Future<void> click(String label) async {
      final button = find.text(label).last;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    String markdown() => tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    await click('Run selected checks (15)');
    expect(runs, 1);
    await click('Markdown');
    final whole = markdown();
    expect(whole, contains('15 tests passed'));
    expect(whole, contains('update editor/parser'));
    expect(whole, contains('update sync/parser'));
    expect(whole, isNot(contains('internal output')));
    for (final path in paths) {
      expect(whole, contains(path));
    }
    await click('Entire plan');
    await click('lib/review · 3 commits');
    final scoped = markdown();
    for (final path in paths) {
      expect(scoped.contains(path), path.contains('/review/'), reason: path);
    }
    expect(scoped, isNot(contains('Empty catch')));
    expect(scoped, contains('3 matching test files started'));
    expect(scoped, isNot(contains('15 tests passed')));
    await click('Select only draft tests (3)');
    expect(find.text('Run selected checks (3)'), findsOneWidget);
    expect(markdown(), contains('Not run in this review.'));
    expect(runs, 1);
    await click('Run selected checks (3)');
    expect(runs, 2);
    expect(markdown(), contains('failed · `test/review/'));
    expect('Selected but not started'.allMatches(markdown()), hasLength(2));
    expect(markdown(), isNot(contains('Not selected')));
    await click('lib/review · 3 commits');
    await click('Entire plan');
    expect('Not selected'.allMatches(markdown()), hasLength(12));
    await click('Select previously failed tests (1)');
    expect(markdown(), contains('failed · `test/review/'));
    await click('Run selected checks (1)');
    await click('Select unfinished checks (2)');
    expect(runs, 3);
    await click('Run selected checks (2)');
    expect(runs, 4);
    expect('passed · `test/review/'.allMatches(markdown()), hasLength(3));
    expect(markdown(), isNot(contains('failed ·')));
    expect(find.textContaining('Select unfinished checks'), findsNothing);
    expect(approveCalls, 0);
  });

  testWidgets('draft summarizes split files and restores every individual part',
      (tester) async {
    workspace.state = workspace.state.copyWith(
      guardrailPolicy: const GuardrailPolicy(maxLocPerCommit: 1),
      uncommittedDiffs: [
        FileDiff(filePath: file.filePath, hunks: [
          for (var i = 1; i <= 3; i++)
            hunk.copyWith(id: 'part$i', oldStart: i * 10, newStart: i * 10),
        ]),
      ],
    );
    await tester.pumpWidget(app(instructions: WorkspaceReviewRequest.prompt));
    await tester.pumpAndSettle();
    Future<void> click(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    String markdown() => tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    await click('Markdown');
    final compact = markdown();
    expect(compact, contains('parser (parts 1–3 of 3)'));
    expect(file.filePath.allMatches(compact), hasLength(1));
    await click('List all 3 commits');
    expect(file.filePath.allMatches(markdown()), hasLength(3));
    for (var i = 1; i <= 3; i++) {
      expect(markdown(), contains('parser (part $i of 3)'));
    }
    await click('Summarize split commits');
    expect(markdown(), compact);
    expect(approveCalls, 0);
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
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(instructions: '/watch', reviewRevision: 1));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Entire plan'));
    await tester.tap(find.text('Entire plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('test · 2 commits').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final draft = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    expect(draft, startsWith('# Changes in `test`'));
    expect(draft, contains('test/parser_test.dart'));
    expect(draft.indexOf('test/z_test.dart'),
        greaterThan(draft.indexOf('test/parser_test.dart')));
    expect(draft, isNot(contains('other/a.dart')));
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      file,
      edit('test/z_test.dart'),
      edit('test/y_test.dart'),
      edit('other/a.dart')
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh review'));
    await tester.pumpAndSettle();
    final refreshed = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    expect(refreshed, startsWith('# Changes in `test`'));
    expect(refreshed, contains('test/y_test.dart'));
    expect(refreshed, isNot(contains('other/a.dart')));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(approveCalls, 0);
  });

  testWidgets('review includes metadata-only paths and oversized proposals',
      (tester) async {
    workspace.state = workspace.state.copyWith(
      guardrailPolicy: const GuardrailPolicy(maxLocPerCommit: 0),
      uncommittedDiffs: [
        file,
        const FileDiff(filePath: 'asset.png', hunks: [], isBinary: true),
      ],
    );
    await tester.pumpWidget(app(
      instructions: '/review',
      onReviewSlicingRules: () async {
        reviewRulesCalls++;
        workspace.state = workspace.state.copyWith(
          guardrailPolicy: const GuardrailPolicy(maxLocPerCommit: 10),
        );
      },
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 blocked by slicing rules'), findsOneWidget);
    await tester.ensureVisible(find.text('Markdown'));
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    final draft = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((text) => text.data?.startsWith('# ') == true)
        .data!;
    expect(draft, contains('`asset.png`'));
    expect(draft, isNot(contains('Excluded files without text hunks')));
    expect(draft, contains('Commit exceeds LOC threshold'));
    await tester
        .ensureVisible(find.textContaining('1 blocked by slicing rules'));
    await tester.tap(find.textContaining('1 blocked by slicing rules'));
    await tester.pumpAndSettle();
    expect(find.text('asset.png'), findsNothing);
    expect(find.text('No text hunks to review'), findsNothing);
    expect(
        find.textContaining('1 individual diff hunk exceeds'), findsOneWidget);
    expect(
        find.textContaining(
            'The smallest limit that clears the line-count blockers in this plan is 1 LOC'),
        findsOneWidget);
    await tester.tap(find.text('Open slicing rules'));
    await tester.pumpAndSettle();
    expect(reviewRulesCalls, 1);
    expect(find.text('Open slicing rules'), findsNothing);
    expect(find.text('2 commit slices proposed'), findsOneWidget);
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
    await tester.pumpWidget(app(
        instructions: '/review',
        onPlanStatus: statuses.add,
        checkRunner: runner));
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

  testWidgets('background checks survive switching chat sessions',
      (tester) async {
    final pending = Completer<SliceCheckResult>();
    final retained = <String, PlanChecks>{};
    var calls = 0;
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) {
        calls++;
        return pending.future;
      },
    );
    PlanChecks? restore(String repository, String snapshot) =>
        retained[snapshot];
    void keep(String repository, String snapshot, PlanChecks checks) {
      retained[snapshot] = checks;
    }

    void discard(String repository, String snapshot, PlanChecks checks) {
      if (identical(retained[snapshot], checks)) retained.remove(snapshot);
    }

    Widget session(String id) => app(
          instructions: '/review',
          sessionId: id,
          key: ValueKey(id),
          checkRunner: runner,
          restoreBackgroundChecks: restore,
          retainBackgroundChecks: keep,
          discardBackgroundChecks: discard,
        );
    await tester.pumpWidget(session('first-session'));
    await tester.pumpAndSettle();
    final run = find.text('Run selected checks (1)');
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pump();
    expect(calls, 1);
    await tester.tap(find.text('Continue in background'));
    await tester.pump();

    await tester.pumpWidget(session('second-session'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Continue in background'), findsOneWidget);
    expect(find.text('Run selected checks (1)'), findsNothing);
    expect(calls, 1);

    pending.complete(const SliceCheckResult(
      status: SliceCheckStatus.passed,
      summary: 'Parser passed',
      command: 'flutter test test/parser_test.dart',
      output: 'ok',
      checkedFiles: ['test/parser_test.dart'],
    ));
    await tester.pumpAndSettle();
    expect(find.text('Parser passed'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('separate plan commands retain their own results',
      (tester) async {
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        cancellation?.onProgress
            ?.call(1, 2, 'flutter test test/parser_test.dart');
        return const SliceCheckResult(
            status: SliceCheckStatus.failed,
            summary: 'Second command failed',
            command: 'flutter test',
            output: 'private details',
            checkedFiles: [
              'test/parser_test.dart',
              'test/z_test.dart'
            ],
            fileStatuses: {
              'test/parser_test.dart': SliceCheckStatus.passed,
              'test/z_test.dart': SliceCheckStatus.failed,
            });
      },
    );
    await tester.pumpWidget(app(checkRunner: runner));
    Future<void> click(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await click('Refine with AI');
    await click('Review and draft PRs');
    await click('Run selected checks (1)');
    await click('Markdown');
    final draft = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .firstWhere((t) => t.data?.startsWith('# ') == true)
        .data!;
    expect(draft, contains('passed · `test/parser_test.dart`'));
    expect(draft, contains('failed · `test/z_test.dart`'));
    expect(draft, isNot(contains('private details')));
    await click('Close');
    await click(proposal.summary);
    expect(find.textContaining('All required targets passed'), findsOneWidget);
    await click('Select this slice');
    await click('Commit locally');
    expect(approveCalls, 0);
    await click('Commit locally');
    expect(approveCalls, 1);
  });

  for (final go in [false, true]) {
    testWidgets(
        'a failed ${go ? "Go package" : "Flutter test"} blocks its separate source even after reselecting tests',
        (tester) async {
      final source = go ? 'api/parser.go' : 'lib/parser.dart';
      final target = go ? 'api/contracts_test.go' : 'test/parser_test.dart';
      workspace.state = workspace.state.copyWith(
        guardrailPolicy: const GuardrailPolicy(maxFilesPerCommit: 1),
        uncommittedDiffs: [
          FileDiff(
              filePath: source,
              hunks: [hunk.copyWith(id: 'source', filePath: source)]),
          if (go)
            FileDiff(filePath: target, hunks: [hunk.copyWith(filePath: target)])
          else
            file,
          FileDiff(filePath: 'test/other_test.dart', hunks: [
            hunk.copyWith(id: 'other', filePath: 'test/other_test.dart')
          ]),
        ],
      );
      final runner = _FakeSliceCheckRunner((
              {required repositoryPath,
              required changedFiles,
              cancellation}) async =>
          SliceCheckResult(
              status: SliceCheckStatus.failed,
              summary: 'Parser failed',
              command:
                  go ? 'go test ./api' : 'flutter test test/parser_test.dart',
              output: 'Parser error',
              checkedFiles: [target],
              fileStatuses: {target: SliceCheckStatus.failed}));
      await tester.pumpWidget(app(instructions: '/watch', checkRunner: runner));
      await tester.pumpAndSettle();
      Future<void> click(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await click(find.text('Review and draft PRs'));
      await click(find.text('Run selected checks (2)'));
      await click(find.text('Select previously failed tests (1)'));
      expect(find.text('Run selected checks (1)'), findsOneWidget);
      await click(find.text('Close'));
      await click(find.byTooltip('chore: update parser'));
      expect(find.text('Retry checks'), findsOneWidget);
      await click(find.text('Select this slice'));
      await click(find.text('Commit locally'));
      expect(find.textContaining('must pass before Otto'), findsOneWidget);
      expect(approveCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  test('related Go package tests are discovered and matched', () {
    final repository = Directory.systemTemp.createTempSync('otto-related-go-');
    addTearDown(() => repository.deleteSync(recursive: true));
    final goPackage = Directory('${repository.path}/cmd/daemon')
      ..createSync(recursive: true);
    File('${repository.path}/go.mod')
        .writeAsStringSync('module example.com/otto\n');
    File('${goPackage.path}/plan_review_related_test.go').writeAsStringSync(
        'package api\n\nfunc TestRelated(t *testing.T) {}\n');
    File('${goPackage.path}/scoped_commit_api.go')
        .writeAsStringSync('package api\n\nfunc Changed() {}\n');
    File('${goPackage.path}/scoped_commit_api_test.go').writeAsStringSync(
        'package api\n\nfunc TestChanged(t *testing.T) {}\n');
    expect(
      relatedTests(repository.path, ['cmd/daemon/scoped_commit_api.go']),
      contains('cmd/daemon/plan_review_related_test.go'),
    );
    expect(
      matchingTargets(
        ['cmd/daemon/scoped_commit_api_test.go'],
        ['cmd/daemon/plan_review_related_test.go'],
      ),
      contains('cmd/daemon/plan_review_related_test.go'),
    );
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
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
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

  testWidgets(
      'source-only slice offers related checks and blocks a known failure',
      (tester) async {
    const source = 'lib/parser.dart';
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [
      FileDiff(filePath: source, hunks: [hunk.copyWith(filePath: source)])
    ]);
    var attempts = 0;
    final runner = _FakeSliceCheckRunner(
      ({required repositoryPath, required changedFiles, cancellation}) async {
        expect(changedFiles, [source]);
        if (++attempts == 2) throw StateError('Runner offline');
        if (attempts == 3) {
          return const SliceCheckResult(
              status: SliceCheckStatus.unavailable,
              summary: 'No test target',
              command: '',
              output: '',
              checkedFiles: []);
        }
        return const SliceCheckResult(
            status: SliceCheckStatus.failed,
            summary: 'Parser failed',
            command: 'flutter test test/parser_test.dart',
            output: 'Parser error',
            checkedFiles: ['test/parser_test.dart']);
      },
    );
    await tester.pumpWidget(app(checkRunner: runner));
    Future<void> click(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await click('Live local grouping');
    await click('parser');
    await click('Run related checks');
    expect(find.text('Retry checks'), findsOneWidget);
    for (final reason in ['Runner offline', 'No test target']) {
      await click('Retry checks');
      expect(find.textContaining(reason), findsWidgets);
      expect(find.text('Retry checks'), findsOneWidget);
    }
    await click('Select this slice');
    await click('Commit locally');
    expect(find.textContaining('must pass before Otto'), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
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
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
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
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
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
    await workspace.updateGuardrailPolicy(const GuardrailPolicy(
      maxLocPerCommit: 0,
    ));
    await tester.pumpWidget(app());
    await proposeAndSelect(tester);

    await tester.tap(find.text('Commit locally'));
    await tester.pumpAndSettle();

    expect(find.text('1 / 0 changed lines'), findsOneWidget);
    expect(find.textContaining('1 line over the limit'), findsOneWidget);
    expect(find.text('Edit slicing instructions'), findsOneWidget);
    if (captureDesigns) {
      await tester.ensureVisible(find.text('Edit slicing instructions'));
    }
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
    await workspace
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

  testWidgets('live review detects IDE saves and refreshes without copying',
      (tester) async {
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(instructions: '/watch', reviewRevision: 1));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsOneWidget);
    workspace.beforeRefresh = () {
      workspace.beforeRefresh = null;
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [
        file,
        FileDiff(
            filePath: 'next.dart',
            hunks: [hunk.copyWith(id: 'next', filePath: 'next.dart')]),
      ]);
    };
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsNothing);
    await tester.tap(find.text('Refresh review'));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsOneWidget);
    expect(find.textContaining('· 2 files'), findsWidgets);
    expect(approveCalls, 0);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('/watch starts clean and keeps watching after review',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
    await tester.pumpWidget(app(instructions: '/watch'));
    await tester.pumpAndSettle();
    expect(find.text('Watching for changes'), findsOneWidget);
    workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byTooltip('test: update parser'), findsOneWidget);
    await tester.pumpWidget(app(instructions: '/watch', reviewRevision: 1));
    await tester.pumpAndSettle();
    expect(find.text('Copy draft'), findsOneWidget);
    // An IDE revert during review must be picked up without another save.
    workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Copy draft'), findsNothing);
    expect(find.text('Refresh review'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Watching for changes'), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live grouping watches a clean workspace across save and revert',
      (tester) async {
    workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    expect(find.text('Watching for changes'), findsOneWidget);
    expect(find.text('No working tree changes to analyze.'), findsNothing);
    for (var n = 0; n < 2; n++) {
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byTooltip('test: update parser'), findsOneWidget);
      workspace.state = workspace.state.copyWith(uncommittedDiffs: []);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Watching for changes'), findsOneWidget);
      expect(find.byTooltip('test: update parser'), findsNothing);
    }
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live grouping stops when the active branch changes',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    final refreshCallsBeforeSwitch = workspace.refreshCalls;

    workspace.state = workspace.state.copyWith(
      currentBranch: 'feature/parallel-work',
      verifiedBranch: 'feature/parallel-work',
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.textContaining('Branch changed · live grouping stopped'),
        findsOneWidget);
    expect(approveCalls, 0);

    await tester.pump(const Duration(seconds: 10));
    expect(workspace.refreshCalls, refreshCallsBeforeSwitch);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live grouping pairs tests locally and waits for idle edits',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('test: update parser'), findsOneWidget);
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
    expect(find.text('Updating commit groups'), findsOneWidget);
    expect(find.text('Update your commit plan'), findsNothing);
    expect(find.text('Review and draft PRs'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('chore: update parser'), findsOneWidget);
    expect(find.byTooltip('test: update parser'), findsNothing);
    expect(workspace.refreshCalls, 0);
    workspace.beforeRefresh = () {
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [file]);
    };
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(workspace.refreshCalls, greaterThanOrEqualTo(1));
    expect(find.byTooltip('test: update parser'), findsOneWidget);
    await tester.tap(find.text('Live local grouping'));
    final stoppedRefreshCalls = workspace.refreshCalls;
    await tester.pump(const Duration(seconds: 10));
    expect(workspace.refreshCalls, stoppedRefreshCalls);
    expect(approveCalls, 0);
  });

  testWidgets('live grouping shows connected agents working in this workspace',
      (tester) async {
    workspace.state = workspace.state.copyWith(activeAgents: const [
      IdeAgentProfile(
        id: 'claude_code',
        name: 'Claude Code',
        description: 'Local CLI agent',
        colorHex: '#D97757',
        iconKey: 'claude',
        isActive: true,
        status: 'working',
        activeFiles: ['lib/parser.dart', 'test/parser_test.dart'],
      ),
      IdeAgentProfile(
        id: 'vscode',
        name: 'VS Code',
        description: 'Local IDE agent',
        colorHex: '#007ACC',
        iconKey: 'vscode',
        isActive: true,
        status: 'watching_realtime',
      ),
    ]);

    await tester.pumpWidget(app());
    expect(find.textContaining('connected coding agent'), findsNothing);
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();

    expect(find.textContaining('1 connected coding agent is working'),
        findsOneWidget);
    expect(
        find.textContaining('Claude Code · lib/parser.dart'), findsOneWidget);
    expect(find.textContaining('VS Code'), findsNothing);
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
      final parser =
          tester.getTopLeft(find.byTooltip('test: update parser')).dy;
      final usage = tester.getTopLeft(find.byTooltip('chore: update usage')).dy;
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
    await tester.tap(find.byTooltip('test: update parser'));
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
    expect(find.byTooltip('test: update parser'), findsOneWidget);
    expect(find.text('Update your commit plan'), findsNothing);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a late success cannot cover a file edited during checks',
      (tester) async {
    final events = <AgentChatLifecycleEvent>[];
    final runner = _FakeSliceCheckRunner((
        {required repositoryPath, required changedFiles, cancellation}) async {
      workspace.beforeRefresh = () {
        workspace.state = workspace.state.copyWith(uncommittedDiffs: [
          file.copyWith(hunks: [hunk.copyWith(header: 'IDE edit during test')])
        ]);
      };
      return const SliceCheckResult(
          status: SliceCheckStatus.passed,
          command: 'flutter test',
          summary: 'Old success',
          output: '',
          checkedFiles: ['test/parser_test.dart']);
    });
    await tester
        .pumpWidget(app(onLifecycleEvent: events.add, checkRunner: runner));
    await proposeAndSelect(tester);
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Run checks'));
    await tester.tap(find.text('Run checks'));
    await tester.pumpAndSettle();
    expect(find.text('Update your commit plan'), findsOneWidget);
    expect(events.last.kind, AgentChatLifecycleKind.snapshotChanged);
    expect(events.any((e) => e.message.text.contains('Old success')), isFalse);
    expect(approveCalls, 0);
  });

  testWidgets('live grouping detects IDE saves while slice checks run',
      (tester) async {
    final completion = Completer<SliceCheckResult>();
    SliceCheckCancellation? activeCancellation;
    final runner = _FakeSliceCheckRunner((
        {required repositoryPath, required changedFiles, cancellation}) {
      activeCancellation = cancellation;
      return completion.future;
    });
    await tester.pumpWidget(app(instructions: '/watch', checkRunner: runner));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('test: update parser'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Run checks'));
    await tester.tap(find.text('Run checks'));
    await tester.pump();
    expect(activeCancellation, isNotNull);
    workspace.beforeRefresh = () {
      workspace.beforeRefresh = null;
      workspace.state = workspace.state.copyWith(uncommittedDiffs: [
        file.copyWith(hunks: [hunk.copyWith(header: 'saved in IDE')]),
      ]);
    };
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    expect(activeCancellation!.isCancelled, isTrue);
    completion.complete(const SliceCheckResult(
      status: SliceCheckStatus.stopped,
      command: 'flutter test',
      summary: 'Stopped',
      output: '',
      checkedFiles: [],
    ));
    await tester.pumpAndSettle();
    expect(find.text('Update your commit plan'), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('refreshes and blocks checks when the working snapshot changed',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('Refine with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(proposal.conventionalTitle));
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

    expect(find.text('SELECTED'), findsOneWidget);
    expect(find.textContaining('1 file ·'), findsOneWidget);
    await captureDesign(tester, '03');
    expect(find.byTooltip(proposal.conventionalTitle), findsOneWidget);
    expect(savedScope!.hunkFingerprints, hasLength(1));
    await tester.tap(find.text('Live local grouping'));
    await tester.pumpAndSettle();
    expect(find.text(' paused'), findsOneWidget);
    expect(savedScope!.sliceId, proposal.id);
    await tester.ensureVisible(find.text('Clear selection'));
    await tester.tap(find.text('Clear selection'));
    await tester.pumpAndSettle();
    expect(savedScope, isNull);
    expect(find.text('SELECTED'), findsNothing);
    expect(find.text(' on'), findsOneWidget);
    expect(approveCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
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
    expect(find.textContaining('Prompt reopened.'), findsNothing);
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
    expect(find.byTooltip(proposal.conventionalTitle), findsNothing);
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
