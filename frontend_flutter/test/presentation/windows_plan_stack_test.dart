import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_plan_stack.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _Workspace extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  _Workspace(super.initial);

  @override
  String get activeRepositoryPath => state.repositoryPath;

  @override
  bool applySplit(WorkspaceState before, String sourceId,
          List<AtomicCommitUnit> parts) =>
      false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async {}

  @override
  void selectCommit(String? id) => state = state.copyWith(selectedCommitId: id);

  @override
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async {}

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

void main() {
  registerDesignFonts();
  late _Workspace workspace;

  Widget app(WorkspaceState state,
      {VoidCallback? onViewWorkingChanges,
      bool isDagMode = false,
      ValueChanged<bool>? onToggleDagMode,
      Future<AtomicCommitUnit?> Function({
        required AtomicCommitUnit currentSlice,
        required String newSliceTitle,
        required List<DiffHunk> selectedHunks,
      })? onCreateNewSlice,
      ValueChanged<List<AtomicCommitUnit>>? onRunSplitChecks}) {
    workspace = _Workspace(state);
    return ProviderScope(
      overrides: [workspaceProvider.overrideWith((ref) => workspace)],
      child: MaterialApp(
        debugShowCheckedModeBanner: !captureDesigns,
        theme: ThemeData(
            brightness: captureDesigns ? Brightness.dark : Brightness.light,
            splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: WindowsPlanStack(
            onViewWorkingChanges: onViewWorkingChanges,
            isDagMode: isDagMode,
            onToggleDagMode: onToggleDagMode,
            onCreateNewSlice: onCreateNewSlice,
            onRunSplitChecks: onRunSplitChecks,
          ),
        ),
      ),
    );
  }

  testWidgets('orders real commits by dependency and expands changed files',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final child = AtomicCommitUnit(
      id: 'child',
      summary: 'extract tokenizer',
      type: 'feat',
      scope: 'diff',
      branchName: 'parser',
      parentCommitId: 'base',
      changedFiles: const ['lib/parser.dart'],
      additions: 12,
      deletions: 3,
    );
    final base = AtomicCommitUnit(
      id: 'base',
      summary: 'add architecture plan',
      type: 'docs',
      branchName: 'docs',
      changedFiles: const ['docs/plan.md'],
    );
    await tester.pumpWidget(app(WorkspaceState(
      stackGraph: StackDependencyGraph(commits: [child, base]),
      repositoryName: 'Otto',
      currentBranch: 'main',
    )));

    expect(find.text('docs: add architecture plan'), findsOneWidget);
    expect(find.text('feat(diff): extract tokenizer'), findsOneWidget);
    expect(
        tester.getTopLeft(find.text('docs: add architecture plan')).dy,
        lessThan(
            tester.getTopLeft(find.text('feat(diff): extract tokenizer')).dy));

    await tester.tap(find.text('feat(diff): extract tokenizer'));
    await tester.pumpAndSettle();
    expect(find.text('Commit details'), findsNothing);
    expect(find.text('Split selected changes'), findsNothing);
    expect(workspace.state.selectedCommitId, 'child');
  });

  testWidgets('shows an empty state and routes to working changes',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var opened = false;
    await tester.pumpWidget(app(
      WorkspaceState(
        uncommittedDiffs: [
          const FileDiff(filePath: 'lib/a.dart', hunks: []),
        ],
      ),
      onViewWorkingChanges: () => opened = true,
    ));

    expect(find.text('Empty stack'), findsOneWidget);
    await captureDesign(tester, '05');
    expect(find.text('No pending slices'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    await tester.tap(find.text('View working changes'));
    expect(opened, isTrue);
  });

  testWidgets('empty stack actions use Otto desktop controls', (tester) async {
    var opened = false;
    await tester.pumpWidget(app(
      WorkspaceState(),
      onViewWorkingChanges: () => opened = true,
    ));

    expect(find.text('No pending slices'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    await tester.tap(find.text('View working changes'));
    expect(opened, isTrue);
  });

  testWidgets('DAG toggle lays commits out by their dependency depth',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final parent = AtomicCommitUnit(
      id: 'parent',
      summary: 'shared foundation',
      branchName: 'foundation',
    );
    final child = AtomicCommitUnit(
      id: 'child',
      summary: 'dependent slice',
      branchName: 'feature',
      parentCommitId: 'parent',
    );
    var selectedDag = false;
    await tester.pumpWidget(app(
      WorkspaceState(
        stackGraph: StackDependencyGraph(commits: [child, parent]),
        repositoryName: 'Otto',
        currentBranch: 'main',
      ),
      onToggleDagMode: (value) => selectedDag = value,
    ));

    await tester.tap(find.text('DAG'));
    await tester.pumpAndSettle();
    expect(selectedDag, isTrue);

    await tester.pumpWidget(app(
      WorkspaceState(
        stackGraph: StackDependencyGraph(commits: [child, parent]),
        repositoryName: 'Otto',
        currentBranch: 'main',
      ),
      isDagMode: true,
      onToggleDagMode: (value) => selectedDag = value,
    ));

    expect(find.text('Depends · 2'), findsOneWidget);
    expect(find.text('feature'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Base')).dx,
      lessThan(tester.getTopLeft(find.text('Depends · 2')).dx),
    );
  });

  testWidgets('shows a loading state before commit data arrives',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app(WorkspaceState(isLoading: true)));
    expect(find.text('Loading stack…'), findsOneWidget);
    expect(find.text('Reading commits and PR status.'), findsOneWidget);
  });

  testWidgets('splits selected changes and returns to the updated stack',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final selectedHunk = DiffHunk(
      filePath: 'lib/tokenizer.dart',
      oldStart: 1,
      oldLines: 1,
      newStart: 1,
      newLines: 2,
      header: '@@ -1 +1,2 @@',
      lines: [
        DiffLine(type: DiffLineType.addition, content: 'final token = true;'),
        DiffLine(type: DiffLineType.deletion, content: 'final token = false;'),
      ],
    );
    final slice = AtomicCommitUnit(
      id: 'slice',
      summary: 'tokenizer implementation',
      branchName: 'tokenizer',
      prNumber: 43,
      changedFiles: const ['lib/tokenizer.dart'],
      additions: 8,
      deletions: 4,
      includedHunks: [
        selectedHunk,
        DiffHunk(
          filePath: 'lib/tokenizer.dart',
          oldStart: 3,
          oldLines: 1,
          newStart: 3,
          newLines: 1,
          header: '@@ -3 +3 @@',
          lines: [
            DiffLine(type: DiffLineType.addition, content: 'return token;'),
          ],
        ),
      ],
    );
    AtomicCommitUnit? passedSlice;
    String? passedTitle;
    List<DiffHunk>? passedHunks;
    var ranChecks = false;
    await tester.pumpWidget(app(
      WorkspaceState(
        stackGraph: StackDependencyGraph(commits: [slice]),
        repositoryName: 'Otto',
        currentBranch: 'main',
      ),
      onCreateNewSlice: (
          {required currentSlice,
          required newSliceTitle,
          required selectedHunks}) async {
        passedSlice = currentSlice;
        passedTitle = newSliceTitle;
        passedHunks = selectedHunks;
        return AtomicCommitUnit(
          id: 'slice-45',
          summary: newSliceTitle,
          branchName: 'tokenizer-tests',
          prNumber: 45,
          parentCommitId: currentSlice.id,
        );
      },
      onRunSplitChecks: (slices) {
        ranChecks = true;
        expect(slices, hasLength(2));
      },
    ));
    await tester.tap(find.text('#43  feat: tokenizer implementation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-selected-changes')));
    await tester.pumpAndSettle();
    expect(find.text('Split selected changes from slice #1'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('split-hunk-${selectedHunk.id}')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            '2 selected lines from #1 will move to a new slice. The remaining changes stay in #1.'),
        findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('new-slice-title')),
        'test(tokenizer): cover split');
    await tester.ensureVisible(find.byKey(const ValueKey('create-new-slice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-new-slice')));
    await tester.pumpAndSettle();
    expect(passedSlice, same(slice));
    expect(passedTitle, 'test(tokenizer): cover split');
    expect(passedHunks, hasLength(1));
    expect(find.text('Slice split complete'), findsOneWidget);
    expect(find.text('Slice #2 is ready'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('run-split-checks')));
    expect(ranChecks, isTrue);
    await tester.tap(find.byKey(const ValueKey('back-to-stack')));
    await tester.pumpAndSettle();
    expect(find.text('Stack'), findsOneWidget);
  });

  testWidgets('canceling a split returns directly to the unchanged stack',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final parent = AtomicCommitUnit(
        id: 'parent', summary: 'tokenizer', branchName: 'base');
    final hunk = DiffHunk(
      filePath: 'test/tokenizer_test.dart',
      oldStart: 1,
      oldLines: 0,
      newStart: 1,
      newLines: 1,
      header: '@@ -0,0 +1 @@',
      lines: [DiffLine(type: DiffLineType.addition, content: 'test(...)')],
    );
    final child = AtomicCommitUnit(
      id: 'child',
      summary: 'tokenizer tests',
      branchName: 'tests',
      parentCommitId: parent.id,
      prNumber: 45,
      includedHunks: [
        hunk,
        DiffHunk(
          filePath: 'test/tokenizer_test.dart',
          oldStart: 2,
          oldLines: 0,
          newStart: 2,
          newLines: 1,
          header: '@@ -0,0 +2 @@',
          lines: [
            DiffLine(type: DiffLineType.addition, content: 'expect(...)')
          ],
        ),
      ],
    );
    await tester.pumpWidget(app(
      WorkspaceState(
          stackGraph: StackDependencyGraph(commits: [parent, child]),
          repositoryName: 'Otto',
          currentBranch: 'main'),
      onCreateNewSlice: (
              {required currentSlice,
              required newSliceTitle,
              required selectedHunks}) async =>
          null,
    ));
    await tester.tap(find.text('#45  feat: tokenizer tests'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-selected-changes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('split-hunk-${hunk.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cancel-slice-split')));
    await tester.pumpAndSettle();
    expect(find.text('Stack'), findsWidgets);
    expect(find.text('#45  feat: tokenizer tests'), findsOneWidget);
    expect(find.byKey(const ValueKey('move-above-dependency')), findsNothing);
  });
}
