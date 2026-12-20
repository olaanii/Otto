import '../../core/errors/exceptions.dart';
import '../../core/errors/failure.dart';
import '../../core/isolates/diff_tokenizer_isolate.dart';
import '../../core/network/sse_client.dart';
import '../../domain/models/atomic_commit_unit.dart';
import '../../domain/models/diff_hunk.dart';
import '../../domain/models/stack_dependency_graph.dart';
import '../../domain/repositories/i_git_repository.dart';
import '../datasources/daemon_rest_datasource.dart';
import '../datasources/daemon_sse_datasource.dart';

class GitRepositoryImpl implements IGitRepository {
  static const List<String> _stackKeys = [
    'commits',
    'stagedAtomicStack',
    'stagedSlices',
    'stack',
    'active_stack',
  ];

  final IDaemonRestDataSource restDataSource;
  final IDaemonSseDataSource sseDataSource;

  GitRepositoryImpl({
    required this.restDataSource,
    required this.sseDataSource,
  });

  static String? _nonEmptyString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static Map<String, dynamic> _normalizeCommitJson(Map<String, dynamic> raw) {
    final map = Map<String, dynamic>.from(raw);
    if (map['id'] == null && map['sha'] == null) {
      final branchFallback = _nonEmptyString(map['branchName']) ??
          _nonEmptyString(map['branch_name']);
      if (branchFallback != null) {
        map['id'] = branchFallback;
      } else if (map['index'] != null) {
        map['id'] = 'unit-${map['index']}';
      }
    }
    map['summary'] ??= map['title'] ?? map['header'];
    map['branchName'] ??= map['branch_name'];
    map['parentCommitId'] ??= map['parentBranch'] ?? map['base_branch'];
    map['changedFiles'] ??= map['files'];
    if (map['additions'] == null &&
        map['totalAdditions'] == null &&
        map['loc'] is num) {
      map['additions'] = map['loc'];
    }
    if (map['description'] == null &&
        map['bodyBullets'] == null &&
        map['rationale'] is List) {
      map['bodyBullets'] = map['rationale'];
    }
    return map;
  }

  static List<AtomicCommitUnit> _parseCommitStack(dynamic source) {
    return DaemonRestDataSource.extractMapList(source, _stackKeys)
        .map((item) => AtomicCommitUnit.fromJson(_normalizeCommitJson(item)))
        .toList();
  }

  static List<String> _extractConflictFiles(dynamic data) {
    if (data is! Map) return const <String>[];
    final raw = data['conflicting_files'] ?? data['conflicts'];
    if (raw is! List) return const <String>[];
    return raw
        .map((e) =>
            e is Map ? (e['file'] ?? e['path'] ?? e).toString() : e.toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Failure _mapFailure(Object error, String fallbackPrefix) {
    if (error is Failure) return error;
    if (error is GitOperationException) {
      return GitConflictFailure(
        error.message,
        conflictingFiles: error.conflictingFiles,
        statusCode: 409,
        cause: error,
      );
    }
    if (error is ServerException) {
      if (error.statusCode == 409) {
        return GitConflictFailure(
          error.message,
          conflictingFiles: _extractConflictFiles(error.responseData),
          statusCode: 409,
          cause: error,
        );
      }
      return ServerFailure(
        error.message,
        statusCode: error.statusCode,
        cause: error,
      );
    }
    if (error is NetworkException) {
      return NetworkFailure(error.message, cause: error);
    }
    return ServerFailure('$fallbackPrefix: $error', cause: error);
  }

  @override
  Future<
      ({
        List<FileDiff> uncommittedDiffs,
        StackDependencyGraph stackGraph,
        String currentBranch
      })> fetchWorkspaceState() async {
    try {
      // /api/git/analyze refreshes the daemon's staged slices. Read state
      // afterwards so the stack and diff describe the same repository snapshot.
      final analysis = await restDataSource.analyzeDiff();
      final rawDiff = DaemonRestDataSource.rawDiffFromAnalysis(analysis);
      final stateData = await restDataSource.getWorkspaceState();
      final branch = _nonEmptyString(stateData['current_branch']) ??
          _nonEmptyString(stateData['currentBranch']) ??
          (stateData['githubConfig'] is Map
              ? _nonEmptyString(
                  (stateData['githubConfig'] as Map)['defaultBranch'])
              : null) ??
          _nonEmptyString(stateData['base_branch']) ??
          'main';

      final commits = _parseCommitStack(stateData);
      final stackGraph = StackDependencyGraph(commits: commits);

      // Fetch uncommitted raw diff and parse in background isolate
      List<FileDiff> uncommittedDiffs = const [];
      if (rawDiff.trim().isNotEmpty) {
        uncommittedDiffs = await DiffTokenizerIsolate.parseDiffAsync(
          DiffTokenizeRequest(
              rawUnifiedDiff: rawDiff,
              contentHashes: {
                for (final rawFile
                    in ((analysis['report'] as Map?)?['files'] as List? ??
                        const []))
                  if (rawFile is Map && rawFile['content_hash'] is String)
                    (rawFile['new_path'] ?? rawFile['old_path']).toString():
                        rawFile['content_hash'] as String,
              },
              gitObjectHashes: {
                for (final rawFile
                    in ((analysis['report'] as Map?)?['files'] as List? ??
                        const []))
                  if (rawFile is Map && rawFile['git_object_hash'] is String)
                    (rawFile['new_path'] ?? rawFile['old_path']).toString():
                        rawFile['git_object_hash'] as String,
              },
              workingTreeHunks:
                  (analysis['workingTreeHunks'] as List?) ?? const []),
        );
      }

      return (
        uncommittedDiffs: uncommittedDiffs,
        stackGraph: stackGraph,
        currentBranch: branch,
      );
    } catch (e) {
      throw _mapFailure(e, 'Failed to fetch workspace state');
    }
  }

  @override
  Future<String> getRawDiff() async {
    try {
      return await restDataSource.getRawDiff();
    } catch (e) {
      throw _mapFailure(e, 'Failed to retrieve raw diff');
    }
  }

  @override
  Future<void> switchWorkspaceBranch(String branch) async {
    try {
      final response = await restDataSource.switchWorkspaceBranch(branch);
      if (response['ok'] != true) {
        throw ServerException(
          response['error']?.toString() ?? 'Could not switch workspace branch',
        );
      }
    } catch (e) {
      throw _mapFailure(e, 'Failed to switch workspace branch');
    }
  }

  @override
  Future<AtomicCommitUnit> createAtomicCommit({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) async {
    try {
      final data = await restDataSource.createCommit(
        summary: summary,
        description: description,
        type: type,
        scope: scope,
        hunks: hunks,
        metadataFiles: metadataFiles,
        metadataFileHashes: metadataFileHashes,
      );
      if (data['ok'] == false) {
        final msg = _nonEmptyString(data['error']) ??
            _nonEmptyString(data['output']) ??
            'Commit rejected by daemon';
        throw ServerFailure(msg);
      }

      final commitMap = data['commit'] is Map
          ? Map<String, dynamic>.from(data['commit'] as Map)
          : Map<String, dynamic>.from(data);
      final normalized = _normalizeCommitJson(commitMap);
      normalized['summary'] ??= summary;
      normalized['description'] ??= description;
      normalized['type'] ??= type;
      if (scope != null) normalized['scope'] ??= scope;
      normalized['changedFiles'] ??= {
        ...hunks.map((h) => h.filePath),
        ...metadataFiles,
      }.toList();
      normalized['additions'] ??=
          hunks.fold<int>(0, (sum, h) => sum + h.additionsCount);
      normalized['deletions'] ??=
          hunks.fold<int>(0, (sum, h) => sum + h.deletionsCount);
      return AtomicCommitUnit.fromJson(normalized);
    } catch (e) {
      throw _mapFailure(e, 'Failed to create atomic commit');
    }
  }

  @override
  Future<List<AtomicCommitUnit>> splitCommit({
    required String commitId,
    required List<List<DiffHunk>> partitionedHunks,
    required String newSliceTitle,
  }) async {
    try {
      final list = await restDataSource.splitCommit(
        commitId: commitId,
        partitionedHunks: partitionedHunks,
        newSliceTitle: newSliceTitle,
      );
      return list
          .map((m) => AtomicCommitUnit.fromJson(_normalizeCommitJson(m)))
          .toList();
    } catch (e) {
      throw _mapFailure(e, 'Failed to split commit');
    }
  }

  @override
  Future<Map<String, dynamic>> previewRebase(
    List<String> orderedCommitIds, {
    String? baseBranch,
  }) async {
    try {
      final data = await restDataSource.rebaseStack(
        orderedCommitIds,
        dryRun: true,
        baseBranch: baseBranch,
      );
      if (data['ok'] != true || data['confirmation_token'] is! String) {
        throw ServerException(_nonEmptyString(data['error']) ??
            'Could not prepare rebase approval');
      }
      return data;
    } catch (e) {
      throw _mapFailure(e, 'Rebase preview failed');
    }
  }

  @override
  Future<StackDependencyGraph> rebaseAndReorderStack(
    List<String> orderedCommitIds, {
    required String confirmationToken,
    String? baseBranch,
  }) async {
    try {
      final data = await restDataSource.rebaseStack(
        orderedCommitIds,
        dryRun: false,
        baseBranch: baseBranch,
        confirmationToken: confirmationToken,
      );
      final conflicts = _extractConflictFiles(data);
      if (conflicts.isNotEmpty) {
        final msg = _nonEmptyString(data['error']) ??
            _nonEmptyString(data['message']) ??
            'Rebase conflict detected';
        throw GitConflictFailure(msg,
            conflictingFiles: conflicts, statusCode: 409);
      }
      final commits = _parseCommitStack(data);
      return StackDependencyGraph(commits: commits);
    } catch (e) {
      throw _mapFailure(e, 'Rebase failed');
    }
  }

  @override
  Future<void> pushAtomicStack({
    required List<String> commitIds,
    bool openDraftPrs = true,
  }) async {
    try {
      await restDataSource.pushStack(
        commitIds: commitIds,
        openDraftPrs: openDraftPrs,
      );
    } catch (e) {
      throw _mapFailure(e, 'Failed to push atomic stack');
    }
  }

  @override
  Stream<SseEvent> watchGitEvents() {
    return sseDataSource.eventStream;
  }
}
