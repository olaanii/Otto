import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/domain/repositories/i_git_repository.dart';
import 'package:otto_frontend/domain/usecases/fetch_workspace_state_usecase.dart';
import 'package:otto_frontend/domain/usecases/push_atomic_stack_usecase.dart';
import 'package:otto_frontend/domain/usecases/slice_diff_usecase.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _DelayedGit extends Fake implements IGitRepository {
  final requests = <Completer<String>>[];

  @override
  Future<
      ({
        List<FileDiff> uncommittedDiffs,
        StackDependencyGraph stackGraph,
        String currentBranch
      })> fetchWorkspaceState() async {
    final request = Completer<String>();
    requests.add(request);
    return (
      currentBranch: await request.future,
      uncommittedDiffs: const <FileDiff>[],
      stackGraph: StackDependencyGraph(commits: const []),
    );
  }
}

void main() {
  test('late results and errors cannot overwrite the new workspace', () async {
    final git = _DelayedGit();
    final notifier = WorkspaceNotifier(
      fetchStateUseCase: FetchWorkspaceStateUseCase(git),
      sliceDiffUseCase: SliceDiffUseCase(git),
      pushStackUseCase: PushAtomicStackUseCase(git),
    );
    addTearDown(notifier.dispose);
    notifier.prepareForWorkspaceSwitch('projects/alpha');
    final alpha = notifier.refreshWorkspace();
    notifier.prepareForWorkspaceSwitch('projects/beta');
    final beta = notifier.refreshWorkspace();
    git.requests[2].complete('beta-main');
    await beta;
    git.requests[1].complete('alpha-main');
    git.requests[0].completeError(StateError('stale error'));
    await alpha;
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.repositoryName, 'beta');
    expect(notifier.state.currentBranch, 'beta-main');
    expect(notifier.state.errorMessage, isNull);
    expect(notifier.state.isLoading, isFalse);
  });
}
