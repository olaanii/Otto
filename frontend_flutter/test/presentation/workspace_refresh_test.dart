import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/constants/api_endpoints.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/network/sse_client.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/domain/repositories/i_git_repository.dart';
import 'package:otto_frontend/domain/usecases/fetch_workspace_state_usecase.dart';
import 'package:otto_frontend/domain/usecases/push_atomic_stack_usecase.dart';
import 'package:otto_frontend/domain/usecases/slice_diff_usecase.dart';
import 'package:otto_frontend/core/storage/guardrail_policy_store.dart';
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

class _MemoryGuardrailPolicyStore implements GuardrailPolicyStore {
  final policies = <String, GuardrailPolicy>{};

  @override
  Future<GuardrailPolicy?> read(String repositoryPath) async =>
      policies[repositoryPath];

  @override
  Future<void> write(String repositoryPath, GuardrailPolicy policy) async {
    policies[repositoryPath] = policy;
  }
}

class _ActivityGit extends Fake implements IGitRepository {
  int fetchCount = 0;
  final events = StreamController<SseEvent>.broadcast();

  @override
  Future<
      ({
        List<FileDiff> uncommittedDiffs,
        StackDependencyGraph stackGraph,
        String currentBranch
      })> fetchWorkspaceState() async {
    fetchCount++;
    return (
      currentBranch: 'main',
      uncommittedDiffs: const <FileDiff>[],
      stackGraph: StackDependencyGraph(commits: const []),
    );
  }

  @override
  Stream<SseEvent> watchGitEvents() => events.stream;
}

class _ActivityApiClient extends Fake implements ApiClient {
  _ActivityApiClient(this.workspace);

  final String workspace;
  final requestedPaths = <String>[];

  @override
  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    requestedPaths.add(path);
    final Map<String, dynamic> data;
    if (path == ApiEndpoints.workspaceState) {
      data = {
        'githubConfig': {'connected': false},
        'antigravity': {'worktreePath': workspace},
        'ideProfiles': [
          _profile('vscode', workspace, ['lib/editor.dart']),
          _profile('cursor', r'C:\other-project', ['src/other.ts']),
        ],
      };
    } else if (path == ApiEndpoints.workspaceRecent) {
      data = {
        'current': workspace,
        'currentBranch': 'main',
        'branches': ['main'],
        'recent': [workspace],
      };
    } else if (path == ApiEndpoints.antigravityStatus) {
      data = {
        'ok': true,
        'connected': false,
        // VS Code and Cursor connections are workspace-bound through their
        // confirmed profile even when Antigravity itself is not connected.
        'worktreePath': '',
        'ideProfiles': [
          _profile('vscode', workspace, ['lib/editor.dart', 'lib/chat.dart']),
          _profile('cursor', r'C:\other-project', ['src/other.ts']),
        ],
      };
    } else {
      throw StateError('Unexpected API path: $path');
    }
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data: data as T,
    );
  }

  Map<String, dynamic> _profile(String id, String path, List<String> files) => {
        'id': id,
        'name': id,
        'connected': true,
        'status': 'working',
        'pendingWorkspace': path,
        'activeFiles': files,
      };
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

  test('guardrail policy is saved and restored per workspace', () async {
    final git = _DelayedGit();
    final policies = _MemoryGuardrailPolicyStore();
    final notifier = WorkspaceNotifier(
      fetchStateUseCase: FetchWorkspaceStateUseCase(git),
      sliceDiffUseCase: SliceDiffUseCase(git),
      pushStackUseCase: PushAtomicStackUseCase(git),
      guardrailPolicyStore: policies,
    );
    addTearDown(notifier.dispose);

    notifier.prepareForWorkspaceSwitch('projects/alpha');
    final alpha = notifier.refreshWorkspace();
    git.requests.last.complete('alpha-main');
    await alpha;
    const alphaPolicy = GuardrailPolicy(maxFilesPerCommit: 7);
    await notifier.updateGuardrailPolicy(alphaPolicy);
    expect(notifier.state.guardrailPolicy, alphaPolicy);

    notifier.prepareForWorkspaceSwitch('projects/beta');
    final beta = notifier.refreshWorkspace();
    git.requests.last.complete('beta-main');
    await beta;
    expect(notifier.state.guardrailPolicy, const GuardrailPolicy());

    notifier.prepareForWorkspaceSwitch('projects/alpha');
    final alphaAgain = notifier.refreshWorkspace();
    git.requests.last.complete('alpha-main');
    await alphaAgain;
    expect(notifier.state.guardrailPolicy, alphaPolicy);
  });

  test('typing updates editor activity and saved edits refresh the workspace',
      () async {
    const workspace = r'C:\projects\alpha';
    final git = _ActivityGit();
    addTearDown(git.events.close);
    final api = _ActivityApiClient(workspace);
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api),
      gitRepositoryProvider.overrideWithValue(git),
      fetchWorkspaceStateUseCaseProvider.overrideWithValue(
        FetchWorkspaceStateUseCase(git),
      ),
      sliceDiffUseCaseProvider.overrideWithValue(SliceDiffUseCase(git)),
      pushAtomicStackUseCaseProvider.overrideWithValue(
        PushAtomicStackUseCase(git),
      ),
    ]);
    addTearDown(container.dispose);

    final notifier = container.read(workspaceProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(notifier.state.repositoryPath, workspace);
    expect(notifier.state.activeAgents.map((agent) => agent.id), ['vscode']);
    final fetchesBeforeActivity = git.fetchCount;

    git.events.add(const SseEvent(event: 'agent_activity', data: '{}'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(git.fetchCount, fetchesBeforeActivity);
    expect(api.requestedPaths.last, ApiEndpoints.antigravityStatus);
    expect(notifier.state.activeAgents.map((agent) => agent.id), ['vscode']);
    expect(notifier.state.activeAgents.single.activeFiles,
        ['lib/editor.dart', 'lib/chat.dart']);

    git.events.add(const SseEvent(
      event: 'agent_activity',
      data: '{"type":"agent_activity","payload":{"status":"saved",'
          '"workspacePath":"C:\\\\projects\\\\beta"}}',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(git.fetchCount, fetchesBeforeActivity);

    final editorStatusRequestsBeforeSave = api.requestedPaths
        .where((path) => path == ApiEndpoints.antigravityStatus)
        .length;
    git.events.add(const SseEvent(
      event: 'agent_activity',
      data: '{"type":"agent_activity","payload":{"status":"saved",'
          '"workspacePath":"C:\\\\projects\\\\alpha",'
          '"files":["lib/chat.dart"]}}',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    git.events.add(const SseEvent(
      event: 'agent_activity',
      data: '{"type":"agent_activity","payload":{"status":"saved",'
          '"workspacePath":"C:\\\\projects\\\\alpha",'
          '"files":["lib/editor.dart"]}}',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(git.fetchCount, fetchesBeforeActivity + 1);
    expect(
      api.requestedPaths
          .where((path) => path == ApiEndpoints.antigravityStatus)
          .length,
      editorStatusRequestsBeforeSave,
    );
    expect(notifier.state.activeAgents.map((agent) => agent.id), ['vscode']);

    git.events.add(const SseEvent(
      event: 'agent_activity',
      data: '{"type":"agent_activity","payload":{"status":"saved",'
          '"workspacePath":"C:\\\\projects\\\\alpha",'
          '"files":["lib/chat.dart"]}}',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    notifier.prepareForWorkspaceSwitch(r'C:\projects\beta');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(git.fetchCount, fetchesBeforeActivity + 1,
        reason: 'a queued save refresh must not run against a new repository');
  });
}
