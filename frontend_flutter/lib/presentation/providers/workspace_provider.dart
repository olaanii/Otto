import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as paths;
import '../../core/constants/api_endpoints.dart';
import '../../core/errors/failure.dart';
import '../../core/network/sse_client.dart';
import '../../core/storage/guardrail_policy_store.dart';
import '../../data/datasources/daemon_rest_datasource.dart';
import '../../data/datasources/daemon_sse_datasource.dart';
import '../../data/repositories/git_repository_impl.dart';
import '../../domain/models/atomic_commit_unit.dart';
import '../../domain/models/diff_hunk.dart';
import '../../domain/models/guardrail_policy.dart';
import '../../domain/models/ide_agent_profile.dart';
import '../../domain/models/stack_dependency_graph.dart';
import '../../domain/repositories/i_git_repository.dart';
import '../../domain/usecases/fetch_workspace_state_usecase.dart';
import '../../domain/usecases/push_atomic_stack_usecase.dart';
import '../../domain/usecases/slice_diff_usecase.dart';
import 'auth_state_provider.dart';

final sseClientProvider = Provider<SseClient>((ref) {
  final storage = ref.watch(secureStorageProvider);
  final client = SseClient(
    url: ApiEndpoints.sseStreamUrl,
    secureStorage: storage,
  );
  ref.onDispose(client.dispose);
  return client;
});

final daemonRestDataSourceProvider = Provider<IDaemonRestDataSource>((ref) {
  final client = ref.watch(apiClientProvider);
  return DaemonRestDataSource(client);
});

final daemonSseDataSourceProvider = Provider<IDaemonSseDataSource>((ref) {
  final sse = ref.watch(sseClientProvider);
  return DaemonSseDataSource(sse);
});

final gitRepositoryProvider = Provider<IGitRepository>((ref) {
  final rest = ref.watch(daemonRestDataSourceProvider);
  final sse = ref.watch(daemonSseDataSourceProvider);
  return GitRepositoryImpl(restDataSource: rest, sseDataSource: sse);
});

final fetchWorkspaceStateUseCaseProvider =
    Provider<FetchWorkspaceStateUseCase>((ref) {
  final repo = ref.watch(gitRepositoryProvider);
  return FetchWorkspaceStateUseCase(repo);
});

final sliceDiffUseCaseProvider = Provider<SliceDiffUseCase>((ref) {
  final repo = ref.watch(gitRepositoryProvider);
  return SliceDiffUseCase(repo);
});

final pushAtomicStackUseCaseProvider = Provider<PushAtomicStackUseCase>((ref) {
  final repo = ref.watch(gitRepositoryProvider);
  return PushAtomicStackUseCase(repo);
});

final gitEventsStreamProvider = StreamProvider<SseEvent>((ref) {
  final repo = ref.watch(gitRepositoryProvider);
  return repo.watchGitEvents();
});

class WorkspaceState {
  final String? commitError;
  final bool isLoading;
  final List<FileDiff> uncommittedDiffs;
  final StackDependencyGraph stackGraph;
  final String currentBranch;

  /// Branch confirmed by the daemon for the currently open repository.
  /// Empty means detached HEAD, unavailable Git, or an older daemon.
  final String verifiedBranch;
  final List<String> localBranches;
  final String? selectedCommitId;
  final String? errorMessage;
  final List<IdeAgentProfile> activeAgents;
  final GuardrailPolicy guardrailPolicy;
  final String repositoryPath;
  final String repositoryName;
  final String? githubUser;
  final String? githubAvatarUrl;
  final bool isGithubConnected;
  final List<String> recentWorkspaces;

  WorkspaceState({
    this.commitError,
    this.isLoading = false,
    this.uncommittedDiffs = const [],
    StackDependencyGraph? stackGraph,
    this.currentBranch = 'main',
    this.verifiedBranch = '',
    this.localBranches = const [],
    this.selectedCommitId,
    this.errorMessage,
    List<IdeAgentProfile>? activeAgents,
    this.guardrailPolicy = const GuardrailPolicy(),
    this.repositoryPath = '',
    this.repositoryName = '',
    this.githubUser,
    this.githubAvatarUrl,
    this.isGithubConnected = false,
    this.recentWorkspaces = const [],
  })  : stackGraph = stackGraph ?? StackDependencyGraph(commits: []),
        activeAgents = activeAgents ?? IdeAgentProfile.defaults;

  WorkspaceState copyWith({
    String? commitError,
    bool? isLoading,
    List<FileDiff>? uncommittedDiffs,
    StackDependencyGraph? stackGraph,
    String? currentBranch,
    String? verifiedBranch,
    List<String>? localBranches,
    String? selectedCommitId,
    bool clearSelectedCommitId = false,
    String? errorMessage,
    List<IdeAgentProfile>? activeAgents,
    GuardrailPolicy? guardrailPolicy,
    String? repositoryPath,
    String? repositoryName,
    String? githubUser,
    String? githubAvatarUrl,
    bool? isGithubConnected,
    List<String>? recentWorkspaces,
  }) {
    return WorkspaceState(
      commitError: commitError,
      isLoading: isLoading ?? this.isLoading,
      uncommittedDiffs: uncommittedDiffs ?? this.uncommittedDiffs,
      stackGraph: stackGraph ?? this.stackGraph,
      currentBranch: currentBranch ?? this.currentBranch,
      verifiedBranch: verifiedBranch ?? this.verifiedBranch,
      localBranches: localBranches ?? this.localBranches,
      selectedCommitId: clearSelectedCommitId
          ? null
          : selectedCommitId ?? this.selectedCommitId,
      errorMessage: errorMessage,
      activeAgents: activeAgents ?? this.activeAgents,
      guardrailPolicy: guardrailPolicy ?? this.guardrailPolicy,
      repositoryPath: repositoryPath ?? this.repositoryPath,
      repositoryName: repositoryName ?? this.repositoryName,
      githubUser: githubUser ?? this.githubUser,
      githubAvatarUrl: githubAvatarUrl ?? this.githubAvatarUrl,
      isGithubConnected: isGithubConnected ?? this.isGithubConnected,
      recentWorkspaces: recentWorkspaces ?? this.recentWorkspaces,
    );
  }
}

List<IdeAgentProfile> _profilesForWorkspace(
  Iterable<IdeAgentProfile> profiles,
  String repositoryPath, {
  String? antigravityWorktreePath,
}) {
  final workspace = repositoryPath.trim();
  if (workspace.isEmpty) return const [];
  final antigravityPath = antigravityWorktreePath?.trim() ?? '';
  return profiles.where((profile) {
    final boundWorkspace = profile.pendingWorkspace?.trim() ?? '';
    if (boundWorkspace.isNotEmpty && paths.equals(boundWorkspace, workspace)) {
      return true;
    }
    return profile.id == 'antigravity' &&
        antigravityPath.isNotEmpty &&
        paths.equals(antigravityPath, workspace);
  }).toList(growable: false);
}

class WorkspaceNotifier extends StateNotifier<WorkspaceState> {
  int _refreshGeneration = 0;
  final FetchWorkspaceStateUseCase _fetchStateUseCase;
  final SliceDiffUseCase _sliceDiffUseCase;
  final PushAtomicStackUseCase _pushStackUseCase;
  final Ref? _ref;
  final GuardrailPolicyStore? _guardrailPolicyStore;

  String get activeRepositoryPath => state.repositoryPath;

  WorkspaceNotifier({
    required FetchWorkspaceStateUseCase fetchStateUseCase,
    required SliceDiffUseCase sliceDiffUseCase,
    required PushAtomicStackUseCase pushStackUseCase,
    Ref? ref,
    GuardrailPolicyStore? guardrailPolicyStore,
  })  : _fetchStateUseCase = fetchStateUseCase,
        _sliceDiffUseCase = sliceDiffUseCase,
        _pushStackUseCase = pushStackUseCase,
        _ref = ref,
        _guardrailPolicyStore = guardrailPolicyStore,
        super(WorkspaceState()) {
    refreshWorkspace();
  }

  /// Poll editor connections without analyzing the working tree or replacing
  /// the user's stack. A newer workspace refresh takes precedence.
  Future<bool> refreshEditorStatus() async {
    final ref = _ref;
    if (ref == null || state.isLoading || state.repositoryPath.trim().isEmpty) {
      return false;
    }
    final generation = _refreshGeneration;
    final path = state.repositoryPath;
    final response = await ref
        .read(apiClientProvider)
        .get<Map<String, dynamic>>(ApiEndpoints.antigravityStatus);
    if (!mounted ||
        generation != _refreshGeneration ||
        state.repositoryPath != path) {
      return false;
    }
    final data = response.data;
    final raw = data?['ideProfiles'];
    final reportedPath = data?['worktreePath'];
    if (data?['ok'] != true || raw is! List || reportedPath is! String) {
      throw StateError('Editor status unavailable for the current workspace.');
    }
    final profiles =
        raw.cast<Map<String, dynamic>>().map(IdeAgentProfile.fromJson);
    final workspaceProfiles = _profilesForWorkspace(
      profiles,
      path,
      antigravityWorktreePath: reportedPath,
    );
    state = state.copyWith(
      activeAgents: workspaceProfiles,
      errorMessage: state.errorMessage,
      commitError: state.commitError,
    );
    return true;
  }

  Future<void> refreshWorkspace() async {
    final generation = ++_refreshGeneration;
    final previousRepositoryPath = state.repositoryPath;
    bool current() =>
        mounted &&
        generation == _refreshGeneration &&
        state.repositoryPath == previousRepositoryPath;
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final res = await _fetchStateUseCase();
      if (!current()) return;
      String repoPath = state.repositoryPath;
      String repoName = state.repositoryName;
      bool isGhConnected = state.isGithubConnected;
      String? ghUser = state.githubUser;
      String? ghAvatar = state.githubAvatarUrl;
      List<String> recents = state.recentWorkspaces;
      List<IdeAgentProfile>? activeAgents;
      String verifiedBranch = '';
      String currentBranch = res.currentBranch;
      List<String> localBranches = const [];

      if (_ref != null) {
        try {
          final client = _ref.read(apiClientProvider);
          final stateResp = await client
              .get<Map<String, dynamic>>(ApiEndpoints.workspaceState);
          if (!current()) return;
          final data = stateResp.data ?? {};
          final gh =
              data['githubConfig'] is Map ? data['githubConfig'] as Map : {};
          isGhConnected = gh['connected'] == true;
          ghUser = (gh['userLogin'] ?? gh['userName']) as String?;
          ghAvatar = gh['avatarUrl'] as String?;
          final ag =
              data['antigravity'] is Map ? data['antigravity'] as Map : {};
          repoPath = (ag['worktreePath'] ?? data['worktreePath'] ?? repoPath)
              as String;
          if (repoPath.isNotEmpty) {
            final normalized = repoPath.replaceAll(r'\', '/');
            final parts =
                normalized.split('/').where((s) => s.isNotEmpty).toList();
            if (parts.isNotEmpty) repoName = parts.last;
          }

          final recentResp = await client
              .get<Map<String, dynamic>>(ApiEndpoints.workspaceRecent);
          if (!current()) return;
          final recentCurrent = recentResp.data?['current'] as String? ?? '';
          if (recentCurrent.isNotEmpty && recentCurrent == repoPath) {
            verifiedBranch = recentResp.data?['currentBranch'] as String? ?? '';
            // Git has no symbolic branch during a rebase or detached checkout.
            // The configured default branch does not describe that checkout.
            currentBranch = verifiedBranch.isEmpty ? 'HEAD' : verifiedBranch;
            localBranches =
                (recentResp.data?['branches'] as List<dynamic>? ?? const [])
                    .whereType<String>()
                    .where((branch) => branch.isNotEmpty)
                    .toList();
          }
          final rawRecent = recentResp.data?['recent'] as List<dynamic>? ?? [];
          if (rawRecent.isNotEmpty) {
            recents = rawRecent.map((e) => e.toString()).toList();
          }
          if (data['ideProfiles'] is List) {
            final profiles = (data['ideProfiles'] as List)
                .whereType<Map<String, dynamic>>()
                .map(IdeAgentProfile.fromJson);
            final activeWorkspace = state.repositoryPath.trim().isNotEmpty
                ? state.repositoryPath
                : repoPath;
            final antigravityPath = ag['worktreePath'] as String?;
            activeAgents = _profilesForWorkspace(
              profiles,
              activeWorkspace,
              antigravityWorktreePath: antigravityPath,
            );
          }
        } catch (_) {}
      }

      if (!current()) return;
      final repositoryChanged = previousRepositoryPath.isNotEmpty &&
          repoPath.isNotEmpty &&
          previousRepositoryPath != repoPath;
      final fallbackPolicy = previousRepositoryPath == repoPath
          ? state.guardrailPolicy
          : const GuardrailPolicy();
      final guardrailPolicy = await _readGuardrailPolicy(
        repoPath,
        fallback: fallbackPolicy,
      );
      if (!current()) return;

      state = state.copyWith(
        isLoading: false,
        uncommittedDiffs: res.uncommittedDiffs,
        stackGraph: res.stackGraph,
        currentBranch: currentBranch,
        verifiedBranch: verifiedBranch,
        localBranches: localBranches,
        repositoryPath: repoPath,
        repositoryName: repoName,
        isGithubConnected: isGhConnected,
        githubUser: ghUser,
        githubAvatarUrl: ghAvatar,
        recentWorkspaces: recents,
        activeAgents: activeAgents,
        guardrailPolicy: guardrailPolicy,
        clearSelectedCommitId: repositoryChanged,
      );
    } catch (e) {
      if (!current()) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
      );
    }
  }

  // The split response already contains the saved partitions. Reanalyzing
  // here would replace them with a new automatic plan.
  bool applySplit(
      WorkspaceState before, String sourceId, List<AtomicCommitUnit> parts) {
    if (!identical(before.stackGraph, state.stackGraph) ||
        before.repositoryPath != state.repositoryPath ||
        before.currentBranch != state.currentBranch ||
        parts.length != 2) return false;
    final commits = state.stackGraph.commits.toList();
    final index = commits.indexWhere((c) => c.id == sourceId);
    if (index < 0) return false;
    commits.replaceRange(index, index + 1, parts);
    final next = index + parts.length;
    if (next < commits.length) {
      commits[next] =
          commits[next].copyWith(parentCommitId: parts.last.branchName);
    }
    state = state.copyWith(
        stackGraph: StackDependencyGraph(commits: commits),
        selectedCommitId: parts.first.id);
    return true;
  }

  void selectCommit(String? commitId) {
    state = state.copyWith(
      selectedCommitId: commitId,
      clearSelectedCommitId: commitId == null,
    );
  }

  Future<GuardrailPolicy> _readGuardrailPolicy(
    String repositoryPath, {
    required GuardrailPolicy fallback,
  }) async {
    final store = _policyStore;
    if (store == null) return fallback;
    try {
      return await store.read(repositoryPath) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  GuardrailPolicyStore? get _policyStore =>
      _guardrailPolicyStore ??
      (_ref == null
          ? null
          : SecureGuardrailPolicyStore(_ref.read(secureStorageProvider)));

  /// Saves the current repository's slicing policy on this device.
  Future<void> updateGuardrailPolicy(GuardrailPolicy policy) async {
    final repositoryPath = state.repositoryPath;
    await _policyStore?.write(repositoryPath, policy);
    if (mounted && state.repositoryPath == repositoryPath) {
      state = state.copyWith(guardrailPolicy: policy);
    }
  }

  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final commit = await _sliceDiffUseCase(
        summary: summary,
        description: description,
        type: type,
        scope: scope,
        selectedHunks: hunks,
        metadataFiles: metadataFiles,
        metadataFileHashes: metadataFileHashes,
        policy: state.guardrailPolicy,
      );
      await refreshWorkspace();
      return commit;
    } catch (e) {
      final message = e is Failure ? e.message : e.toString();
      state = state.copyWith(
          isLoading: false,
          commitError: message.contains('is stale or not part')
              ? 'The selection has changed. Refresh the workspace and select the changes again.'
              : message);
      return null;
    }
  }

  Future<bool> pushStack() async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final ids = state.stackGraph.commits.map((c) => c.id).toList();
      await _pushStackUseCase(commitIds: ids);
      await refreshWorkspace();
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return false;
    }
  }
}

extension WorkspaceNotifierWorkspaceSwitch on WorkspaceNotifier {
  /// Clears repository-specific data before the replacement fetch completes.
  void prepareForWorkspaceSwitch(String repositoryPath) {
    final cleanPath = repositoryPath.trim();
    final parts = cleanPath
        .split(RegExp(r'[\\/]'))
        .where((part) => part.isNotEmpty)
        .toList();
    state = state.copyWith(
      isLoading: true,
      uncommittedDiffs: const [],
      stackGraph: StackDependencyGraph(commits: const []),
      currentBranch: '',
      verifiedBranch: '',
      localBranches: const [],
      clearSelectedCommitId: true,
      errorMessage: null,
      guardrailPolicy: const GuardrailPolicy(),
      repositoryPath: cleanPath,
      repositoryName: parts.isEmpty ? cleanPath : parts.last,
    );
  }
}

final workspaceProvider =
    StateNotifierProvider<WorkspaceNotifier, WorkspaceState>((ref) {
  final fetch = ref.watch(fetchWorkspaceStateUseCaseProvider);
  final slice = ref.watch(sliceDiffUseCaseProvider);
  final push = ref.watch(pushAtomicStackUseCaseProvider);

  final notifier = WorkspaceNotifier(
    fetchStateUseCase: fetch,
    sliceDiffUseCase: slice,
    pushStackUseCase: push,
    ref: ref,
  );

  // Agent tools commonly report one save per file. Coalesce a short write
  // burst into one Git snapshot so a multi-file edit does not start overlapping
  // diff scans and stale workspace requests.
  Timer? agentSaveRefresh;
  ref.onDispose(() => agentSaveRefresh?.cancel());

  // Auto-refresh when SSE events arrive (named events or generic state JSON payloads)
  ref.listen<AsyncValue<SseEvent>>(gitEventsStreamProvider, (_, next) {
    next.whenData((event) {
      if (event.isAgentActivity) {
        final eventWorkspace = event.agentWorkspacePath;
        final currentWorkspace = notifier.activeRepositoryPath;
        if (eventWorkspace != null &&
            (currentWorkspace.trim().isEmpty ||
                !paths.equals(eventWorkspace, currentWorkspace))) {
          return;
        }
        if (event.isAgentFileChange) {
          final workspaceAtEvent = notifier.activeRepositoryPath;
          agentSaveRefresh?.cancel();
          agentSaveRefresh = Timer(const Duration(milliseconds: 180), () {
            if (!paths.equals(
                notifier.activeRepositoryPath, workspaceAtEvent)) {
              return;
            }
            unawaited(notifier.refreshWorkspace());
          });
        } else {
          unawaited(notifier.refreshEditorStatus().catchError((_) => false));
        }
      } else if (event.isWorkspaceUpdate ||
          event.event == 'workspace_changed' ||
          event.event == 'file_changed' ||
          event.event == 'git_diff') {
        notifier.refreshWorkspace();
      }
    });
  });

  return notifier;
});
