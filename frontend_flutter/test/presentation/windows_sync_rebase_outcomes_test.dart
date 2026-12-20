import '../design_capture.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/domain/repositories/i_git_repository.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_sync_rebase_outcomes.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';
import 'package:otto_frontend/core/network/sse_client.dart';

class _Git implements IGitRepository {
  _Git(this.graph);
  final StackDependencyGraph graph;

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
  Future<Map<String, dynamic>> previewRebase(List<String> orderedCommitIds,
          {String? baseBranch}) async =>
      {
        'ok': true,
        'confirmation_token': 'test-token',
        'confirmation_expires_at':
            DateTime.now().add(const Duration(minutes: 1)).toIso8601String(),
      };

  @override
  Future<StackDependencyGraph> rebaseAndReorderStack(
          List<String> orderedCommitIds,
          {required String confirmationToken,
          String? baseBranch}) async =>
      graph;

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
  late _Workspace workspace;
  late List<String> gitCommands;
  bool conflicts = false;
  bool recoveryAvailable = false;
  bool localRebaseInProgress = false;
  bool dirtyForRestore = false;
  bool failRestore = false;
  int openedRebase = 0;
  int openedConflicts = 0;

  setUp(() {
    graph = StackDependencyGraph(commits: [
      AtomicCommitUnit(id: 'c1', summary: 'add docs', branchName: 'docs'),
    ]);
    workspace = _Workspace(WorkspaceState(
      stackGraph: graph,
      currentBranch: 'main',
      verifiedBranch: 'main',
      repositoryName: 'otto',
      repositoryPath: r'C:\repo',
    ));
    gitCommands = [];
    conflicts = false;
    recoveryAvailable = false;
    localRebaseInProgress = false;
    dirtyForRestore = false;
    failRestore = false;
    openedRebase = 0;
    openedConflicts = 0;
  });

  Future<ProcessResult> runGit(
      List<String> args, String workingDirectory) async {
    gitCommands.add(args.join(' '));
    if (args.first == 'reflog') {
      return ProcessResult(
          1, 0, recoveryAvailable ? 'oldsha\trebase (finish): main\n' : '', '');
    }
    if (args.first == 'rev-parse' && args.contains('ORIG_HEAD')) {
      return ProcessResult(1, 0, 'oldsha\n', '');
    }
    if (args.first == 'show' && args.contains('oldsha')) {
      return ProcessResult(
          1, 0, 'oldsha\tbefore rebase\t2026-12-11 10:00:00 +0300\n', '');
    }
    if (args.first == 'status' && args.contains('--porcelain')) {
      return ProcessResult(
          1, 0, dirtyForRestore ? ' M lib/file.dart\n' : '', '');
    }
    if (args.first == 'status') {
      return ProcessResult(
        1,
        0,
        localRebaseInProgress
            ? 'interactive rebase in progress; onto abc123\nYou are currently rebasing branch main.\n'
            : 'On branch main\nnothing to commit, working tree clean\n',
        '',
      );
    }
    if (args.first == 'rev-parse' && args.last == 'HEAD') {
      return ProcessResult(1, 0, 'newsha\n', '');
    }
    if (args.first == 'reset') {
      return ProcessResult(1, failRestore ? 128 : 0, '',
          failRestore ? 'simulated reset error' : '');
    }
    if (args.first == 'update-ref') return ProcessResult(1, 0, '', '');
    if (args.first == 'branch') return ProcessResult(1, 0, 'main\n', '');
    if (args.first == 'rev-parse') {
      return ProcessResult(1, 0, 'origin/main\n', '');
    }
    if (args.first == 'config') return ProcessResult(1, 0, 'origin\n', '');
    if (args.first == 'rev-list') return ProcessResult(1, 0, '2\t1\n', '');
    if (args.first == 'log') {
      return ProcessResult(1, 0, '>a1 local commit\n<b2 remote commit\n', '');
    }
    if (args.first == 'diff' && (conflicts || localRebaseInProgress)) {
      return ProcessResult(1, 0, 'lib/conflict.dart\n', '');
    }
    return ProcessResult(1, 0, '', '');
  }

  Widget app() => ProviderScope(
        overrides: [
          gitRepositoryProvider.overrideWithValue(_Git(graph)),
          workspaceProvider.overrideWith((ref) => workspace),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: !captureDesigns,
          theme: ThemeData(
              brightness: captureDesigns ? Brightness.dark : Brightness.light,
              splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: WindowsSyncRebaseOutcomes(
              gitCommandRunner: runGit,
              onOpenRebase: () => openedRebase++,
              onOpenWorkingChanges: () => openedConflicts++,
            ),
          ),
        ),
      );

  testWidgets('reviews local and remote divergence before opening rebase',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Remote branch diverged'), findsOneWidget);
    await captureDesign(tester, '13');
    expect(find.text('2 local commits and 1 remote commit'), findsOneWidget);
    expect(gitCommands, isNot(contains('fetch --prune origin')));

    await tester.tap(find.text('Review divergence'));
    await tester.pumpAndSettle();
    expect(find.text('>a1 local commit'), findsOneWidget);
    expect(find.text('<b2 remote commit'), findsOneWidget);
    await tester.tap(find.text('Open rebase'));
    await tester.pumpAndSettle();
    expect(openedRebase, 1);
  });

  testWidgets('refresh remote fetches and refreshes the branch comparison',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Refresh remote'));
    await tester.pumpAndSettle();

    expect(gitCommands, contains('fetch --prune origin'));
    expect(find.text('Remote branch diverged'), findsOneWidget);
  });

  testWidgets('conflict outcome offers the working changes view',
      (tester) async {
    conflicts = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Sync has conflicts'), findsOneWidget);
    expect(find.text('Resolve conflicts before pushing'), findsOneWidget);
    expect(find.text('Refresh remote'), findsNothing);
    await tester.tap(find.text('View conflicts'));
    expect(openedConflicts, 1);
  });

  testWidgets(
      'refresh status distinguishes external rebase conflict and completion',
      (tester) async {
    localRebaseInProgress = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Git reports a rebase conflict'), findsOneWidget);
    expect(find.text('CONFLICT DETECTED'), findsOneWidget);
    expect(find.text('lib/conflict.dart'), findsOneWidget);
    expect(find.textContaining('Resolve or abort in your Git client.'),
        findsOneWidget);
    expect(find.text('Refresh Git status'), findsOneWidget);

    localRebaseInProgress = false;
    await tester.tap(find.text('Refresh Git status'));
    await tester.pumpAndSettle();

    expect(find.text('No rebase in progress'), findsOneWidget);
    expect(find.text('STATUS REFRESHED'), findsOneWidget);
    expect(find.textContaining('ended or was aborted'), findsOneWidget);
    expect(find.text('Review updated stack'), findsOneWidget);
    await tester.tap(find.text('Back to Sync'));
    await tester.pumpAndSettle();
    expect(find.text('No rebase in progress'), findsNothing);
    expect(find.text('Remote branch diverged'), findsOneWidget);
  });

  testWidgets('recovery points show the honest empty state and return to sync',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recovery points'));
    await tester.pumpAndSettle();
    expect(find.text('No recovery points'), findsOneWidget);
    expect(find.text('Recovery points appear after supported operations.'),
        findsOneWidget);
    await tester.tap(find.text('Back to sync'));
    await tester.pumpAndSettle();
    expect(find.text('Remote branch diverged'), findsOneWidget);
  });

  testWidgets(
      'recovery point requires review and explicit restore confirmation',
      (tester) async {
    recoveryAvailable = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recovery points'));
    await tester.pumpAndSettle();
    expect(find.text('Recovery history'), findsOneWidget);
    expect(find.text('Before rebase · main'), findsOneWidget);
    await tester.tap(find.text('Before rebase · main'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect recovery point'));
    await tester.pumpAndSettle();
    expect(find.text('Recovery point selected'), findsOneWidget);
    await tester.tap(find.text('Review restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore the pre-rebase snapshot?'), findsOneWidget);
    expect(
      find.text(
          'This replaces local main with the recovery point from before the rebase.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(gitCommands.any((command) => command.startsWith('reset --hard')),
        isFalse);
  });

  testWidgets('restore is blocked when the Git working tree is dirty',
      (tester) async {
    recoveryAvailable = true;
    dirtyForRestore = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recovery points'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Before rebase · main'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect recovery point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(find.text('Protect your work before restoring'), findsOneWidget);
    expect(gitCommands.any((command) => command.startsWith('reset --hard')),
        isFalse);
  });

  testWidgets('confirmed restore preserves a backup before moving local HEAD',
      (tester) async {
    recoveryAvailable = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recovery points'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Before rebase · main'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect recovery point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(find.text('Recovery point restored'), findsOneWidget);
    expect(
      find.text(
          'Local main was restored and the recovery point kept. Previous checks and agent approvals are now stale.'),
      findsOneWidget,
    );
    final backupRefCommands = gitCommands
        .where((command) => command.startsWith('update-ref'))
        .toList();
    expect(backupRefCommands, hasLength(2));
    expect(gitCommands, contains('reset --hard oldsha'));
    expect(
      gitCommands.indexWhere((command) => command.startsWith('update-ref')),
      lessThan(gitCommands.indexOf('reset --hard oldsha')),
    );
  });

  testWidgets('failed restore keeps the recovery point and reports the failure',
      (tester) async {
    recoveryAvailable = true;
    failRestore = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recovery points'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Before rebase · main'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect recovery point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(find.text('Couldn’t restore the recovery point'), findsOneWidget);
    expect(find.textContaining('simulated reset error'), findsOneWidget);
    expect(gitCommands, contains('reset --hard oldsha'));
  });
}
