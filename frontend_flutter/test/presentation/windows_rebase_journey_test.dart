import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/network/sse_client.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/domain/repositories/i_git_repository.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_rebase_journey.dart';
import 'package:otto_frontend/presentation/providers/rebase_canvas_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _Git implements IGitRepository {
  _Git(this.graph, {this.conflict = false});
  final StackDependencyGraph graph;
  final bool conflict;
  final calls = <List<String>>[];

  @override
  Future<Map<String, dynamic>> previewRebase(List<String> order,
          {String? baseBranch}) async =>
      {
        'ok': true,
        'confirmation_token': 'test-token',
        'confirmation_expires_at':
            DateTime.now().add(const Duration(minutes: 1)).toIso8601String(),
      };

  @override
  Future<StackDependencyGraph> rebaseAndReorderStack(List<String> order,
      {required String confirmationToken, String? baseBranch}) async {
    calls.add(List.of(order));
    if (conflict) throw StateError('Rebase conflict on lib/file.dart');
    return graph;
  }

  @override
  Future<
          ({
            List<FileDiff> uncommittedDiffs,
            StackDependencyGraph stackGraph,
            String currentBranch
          })>
      fetchWorkspaceState() async => (
            uncommittedDiffs: const <FileDiff>[],
            stackGraph: graph,
            currentBranch: 'main'
          );
  @override
  Future<String> getRawDiff() async => '';

  @override
  Future<void> switchWorkspaceBranch(String branch) async {}
  @override
  Future<AtomicCommitUnit> createAtomicCommit(
          {required String summary,
          String? description,
          required String type,
          String? scope,
          required List<DiffHunk> hunks,
          List<String> metadataFiles = const [],
          Map<String, String> metadataFileHashes = const {}}) =>
      throw UnimplementedError();
  @override
  Future<List<AtomicCommitUnit>> splitCommit(
          {required String commitId,
          required List<List<DiffHunk>> partitionedHunks,
          required String newSliceTitle}) =>
      throw UnimplementedError();
  @override
  Future<void> pushAtomicStack(
      {required List<String> commitIds, bool openDraftPrs = true}) async {}
  @override
  Stream<SseEvent> watchGitEvents() => const Stream.empty();
}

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
  Future<AtomicCommitUnit?> commitSelectedHunks(
          {required String summary,
          String? description,
          required String type,
          String? scope,
          required List<DiffHunk> hunks,
          List<String> metadataFiles = const [],
          Map<String, String> metadataFileHashes = const {}}) async =>
      null;
  @override
  Future<bool> pushStack() async => true;
}

void main() {
  registerDesignFonts();
  late StackDependencyGraph graph;
  late _Git git;
  late _Workspace workspace;

  setUp(() {
    graph = StackDependencyGraph(commits: [
      AtomicCommitUnit(
          id: 'c1', summary: 'add docs', type: 'docs', branchName: 'docs'),
      AtomicCommitUnit(
          id: 'c2',
          summary: 'extract parser',
          type: 'feat',
          scope: 'diff',
          branchName: 'parser',
          parentCommitId: 'c1'),
    ]);
    git = _Git(graph, conflict: true);
    workspace = _Workspace(WorkspaceState(
        stackGraph: graph, repositoryName: 'Otto', currentBranch: 'main'));
  });

  Widget app({
    VoidCallback? onViewDependencies,
    VoidCallback? onViewWorkingChanges,
  }) =>
      ProviderScope(
        overrides: [
          gitRepositoryProvider.overrideWithValue(git),
          workspaceProvider.overrideWith((ref) => workspace),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: !captureDesigns,
          theme: ThemeData(
              brightness: captureDesigns ? Brightness.dark : Brightness.light,
              splashFactory: NoSplash.splashFactory),
          home: Scaffold(
              body: WindowsRebaseJourney(
            onViewDependencies: onViewDependencies,
            onViewWorkingChanges: onViewWorkingChanges,
          )),
        ),
      );

  testWidgets('preview prepares a todo plan without running Git',
      (tester) async {
    await tester.pumpWidget(app());
    expect(find.text('Commit order'), findsOneWidget);
    expect(find.text('Rebase canvas'), findsNWidgets(2));
    await tester.tap(find.text('Preview rebase'));
    await tester.pumpAndSettle();
    expect(find.text('Review the proposed rebase order'), findsOneWidget);
    expect(find.text('Proposed todo order'), findsOneWidget);
    expect(
        find.text(
            'Otto prepares the todo plan. Git performs the rebase when you run it.'),
        findsOneWidget);
    expect(find.textContaining('pick  #1  ·  add docs'), findsOneWidget);
    expect(
        find.text('Order  ·  base branch first, dependent slices after (main)'),
        findsOneWidget);
    expect(find.text('Prepare todo plan'), findsOneWidget);
    expect(git.calls, isEmpty);
    await tester.tap(find.text('Prepare todo plan'));
    await tester.pumpAndSettle();
    expect(find.text('Rebase plan'), findsOneWidget);
    await captureDesign(tester, '08');
    expect(find.text('Review the order'), findsOneWidget);
    expect(find.text('Copy todo plan'), findsOneWidget);
    expect(find.textContaining('Otto has not run Git. Copy this plan'),
        findsOneWidget);
    expect(git.calls, isEmpty);
    await tester.tap(find.text('Back to plan'));
    await tester.pumpAndSettle();
    expect(git.calls, isEmpty);
    expect(find.text('Commit order'), findsOneWidget);
  });

  testWidgets('conflict outcome offers view and resolution check actions',
      (tester) async {
    var openedConflicts = false;
    await tester.pumpWidget(app(
      onViewWorkingChanges: () => openedConflicts = true,
    ));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(WindowsRebaseJourney)),
    );
    final notifier = container.read(rebaseCanvasProvider.notifier);
    await notifier.prepareTodoPlan();
    await notifier.executeRebase();
    await tester.pumpAndSettle();

    expect(find.text('Merge conflict'), findsOneWidget);
    expect(find.text('View conflict'), findsOneWidget);
    expect(find.text('Check resolution'), findsOneWidget);
    await tester.tap(find.text('View conflict'));
    expect(openedConflicts, isTrue);
    await tester.tap(find.text('Check resolution'));
    await tester.pumpAndSettle();
    expect(find.text('Merge conflict'), findsNothing);
    expect(find.text('Commit order'), findsOneWidget);
  });

  testWidgets('dependency violation offers a route to the stack DAG',
      (tester) async {
    var viewedDependencies = false;
    await tester.pumpWidget(app(
      onViewDependencies: () => viewedDependencies = true,
    ));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(WindowsRebaseJourney)),
    );
    container.read(rebaseCanvasProvider.notifier).reorderCommit(1, 0);
    await tester.pumpAndSettle();

    expect(find.text('View dependencies'), findsOneWidget);
    expect(find.textContaining('No stack order was changed'), findsOneWidget);
    await tester.tap(find.text('View dependencies'));
    expect(viewedDependencies, isTrue);
  });

  testWidgets(
      'plan preparation error does not run Git and offers retry or refresh',
      (tester) async {
    await tester.pumpWidget(app());
    final container = ProviderScope.containerOf(
      tester.element(find.byType(WindowsRebaseJourney)),
    );
    final notifier = container.read(rebaseCanvasProvider.notifier);
    notifier.setCommitAction('c1', 'drop');
    notifier.setCommitAction('c2', 'drop');
    notifier.preparePlan();
    await tester.pumpAndSettle();

    expect(find.text('Could not prepare the todo plan'), findsOneWidget);
    expect(find.text('PREPARATION ERROR'), findsOneWidget);
    expect(find.text('The Git rebase was not run.'), findsOneWidget);
    expect(find.text('Retry preparation'), findsOneWidget);
    expect(find.text('Back to rebase plan'), findsOneWidget);
    expect(git.calls, isEmpty);

    await tester.tap(find.text('Retry preparation'));
    await tester.pumpAndSettle();
    expect(find.text('Could not prepare the todo plan'), findsOneWidget);
    await tester.tap(find.text('Back to rebase plan'));
    await tester.pumpAndSettle();
    expect(find.text('Could not prepare the todo plan'), findsNothing);
    expect(find.text('Commit order'), findsOneWidget);
    expect(git.calls, isEmpty);
  });

  testWidgets('selected commit action is included in the todo plan',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.textContaining('feat(diff): extract parser'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose action'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Squash'));
    await tester.pumpAndSettle();
    expect(find.text('SQUASH'), findsOneWidget);
    await tester.tap(find.text('Preview rebase'));
    await tester.pumpAndSettle();
    expect(find.textContaining('squash  #2'), findsOneWidget);
    expect(find.textContaining('extract parser'), findsOneWidget);
    expect(git.calls, isEmpty);
  });
}
