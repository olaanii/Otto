import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../../core/constants/api_endpoints.dart';
import '../../core/errors/exceptions.dart';
import '../../core/network/api_client.dart';
import '../../domain/models/diff_hunk.dart';
import '../../domain/models/llm_provider_config.dart';

abstract class IDaemonRestDataSource {
  Future<Map<String, dynamic>> getWorkspaceState();
  Future<Map<String, dynamic>> switchWorkspaceBranch(String branch);
  Future<String> getRawDiff();
  Future<Map<String, dynamic>> analyzeDiff({
    String? baseRef,
    bool staged = false,
  });
  Future<Map<String, dynamic>> createCommit({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  });
  Future<List<Map<String, dynamic>>> splitCommit({
    required String commitId,
    required List<List<DiffHunk>> partitionedHunks,
    required String newSliceTitle,
  });
  Future<Map<String, dynamic>> rebaseStack(
    List<String> orderedCommitIds, {
    required bool dryRun,
    String? baseBranch,
    String? confirmationToken,
  });
  Future<void> pushStack({
    required List<String> commitIds,
    required bool openDraftPrs,
  });
  Future<List<Map<String, dynamic>>> getLlmProviders();
  Future<List<Map<String, dynamic>>> refineStackWithAi({
    required List<FileDiff> diffs,
    required LlmProviderConfig provider,
    String? additionalContext,
    String? baseBranch,
  });
  Future<Map<String, dynamic>> generateConventionalCommit({
    required List<DiffHunk> hunks,
    required LlmProviderConfig provider,
  });
}

class DaemonRestDataSource implements IDaemonRestDataSource {
  final ApiClient apiClient;

  DaemonRestDataSource(this.apiClient);

  /// Extracts the first matching list of JSON maps across candidate [keys],
  /// checking top-level fields first and an optional nested `state` object.
  static List<Map<String, dynamic>> extractMapList(
    dynamic source,
    List<String> keys,
  ) {
    if (source is! Map) return const [];
    final map = Map<String, dynamic>.from(source);
    for (final key in keys) {
      final value = map[key];
      if (value is List) {
        return value
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    final nestedState = map['state'];
    if (nestedState is Map) {
      return extractMapList(nestedState, keys);
    }
    return const [];
  }

  @override
  Future<Map<String, dynamic>> getWorkspaceState() async {
    final response = await apiClient.get<Map<String, dynamic>>(
      ApiEndpoints.state,
    );
    return response.data ?? <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> switchWorkspaceBranch(String branch) async {
    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.workspaceSwitchBranch,
      data: {'branch': branch},
    );
    return response.data ?? <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> analyzeDiff({
    String? baseRef,
    bool staged = false,
  }) async {
    final payload = <String, dynamic>{
      if (baseRef != null && baseRef.isNotEmpty) 'base_ref': baseRef,
      if (staged) 'staged': true,
    };

    try {
      final response = await apiClient.post<dynamic>(
        ApiEndpoints.analyzeDiff,
        data: payload,
      );
      return _normalizeAnalyzeResponse(response.data);
    } on ServerException catch (e) {
      if (e.statusCode != 404 && e.statusCode != 405 && e.statusCode != 501) {
        rethrow;
      }
      final fallbackResponse = await apiClient.get<dynamic>(
        ApiEndpoints.analyzeDiff,
      );
      return _normalizeAnalyzeResponse(fallbackResponse.data);
    }
  }

  Map<String, dynamic> _normalizeAnalyzeResponse(dynamic data) {
    if (data is String) {
      final trimmed = data.trimLeft().toLowerCase();
      if (trimmed.startsWith('<!doctype') || trimmed.startsWith('<html')) {
        return <String, dynamic>{};
      }
      return <String, dynamic>{'diff': data};
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return <String, dynamic>{};
  }

  @override
  Future<String> getRawDiff() async => rawDiffFromAnalysis(await analyzeDiff());

  static String rawDiffFromAnalysis(Map<String, dynamic> data) {
    final directDiff = data['diff'];
    if (directDiff is String && directDiff.trim().isNotEmpty) {
      return directDiff;
    }
    final report = data['report'];
    if (report is Map) {
      return _reconstructUnifiedDiffFromReport(
          Map<String, dynamic>.from(report));
    }
    if (directDiff is String) {
      return directDiff;
    }
    return '';
  }

  static String _reconstructUnifiedDiffFromReport(Map<String, dynamic> report) {
    final rawFiles = report['files'];
    if (rawFiles is! List || rawFiles.isEmpty) return '';

    final buffer = StringBuffer();
    for (final rawFile in rawFiles) {
      if (rawFile is! Map) continue;
      final file = Map<String, dynamic>.from(rawFile);
      final isBinary = file['is_binary'] == true;

      final oldPath = (file['old_path'] ??
              file['oldPath'] ??
              file['new_path'] ??
              file['newPath'] ??
              '')
          .toString();
      final newPath = (file['new_path'] ??
              file['newPath'] ??
              file['old_path'] ??
              file['oldPath'] ??
              '')
          .toString();
      if (oldPath.isEmpty && newPath.isEmpty) continue;

      final status = (file['status'] ?? 'modified').toString().toLowerCase();
      buffer.writeln('diff --git a/$oldPath b/$newPath');
      if (status == 'added') {
        buffer.writeln('new file mode 100644');
        buffer.writeln('--- /dev/null');
        buffer.writeln('+++ b/$newPath');
      } else if (status == 'deleted') {
        buffer.writeln('deleted file mode 100644');
        buffer.writeln('--- a/$oldPath');
        buffer.writeln('+++ /dev/null');
      } else {
        buffer.writeln('--- a/$oldPath');
        buffer.writeln('+++ b/$newPath');
      }

      if (isBinary) {
        buffer.writeln('Binary files a/$oldPath and b/$newPath differ');
        continue;
      }

      final rawHunks = file['hunks'];
      if (rawHunks is! List) continue;
      for (final rawHunk in rawHunks) {
        if (rawHunk is! Map) continue;
        final hunk = Map<String, dynamic>.from(rawHunk);
        final header = (hunk['header'] ?? '').toString();
        if (header.startsWith('@@ ')) {
          buffer.writeln(header);
        } else {
          final oldStart = hunk['old_start'] ?? 1;
          final oldLines = hunk['old_lines'] ?? 0;
          final newStart = hunk['new_start'] ?? 1;
          final newLines = hunk['new_lines'] ?? 0;
          buffer.writeln('@@ -$oldStart,$oldLines +$newStart,$newLines @@');
        }

        final rawLines = hunk['lines'];
        if (rawLines is! List) continue;
        for (final rawLine in rawLines) {
          if (rawLine is! Map) continue;
          final line = Map<String, dynamic>.from(rawLine);
          final lineType = (line['type'] ?? ' ').toString();
          final prefix = switch (lineType) {
            '+' || 'addition' => '+',
            '-' || 'deletion' => '-',
            _ => ' ',
          };
          final content = (line['content'] ?? '').toString();
          buffer.writeln('$prefix$content');
        }
      }
    }
    return buffer.toString();
  }

  @override
  Future<Map<String, dynamic>> createCommit({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
    List<String> metadataFiles = const [],
    Map<String, String> metadataFileHashes = const {},
  }) async {
    final scopePart = (scope != null && scope.isNotEmpty) ? '($scope)' : '';
    final header = '$type$scopePart: $summary';
    final fullMessage = (description != null && description.trim().isNotEmpty)
        ? '$header\n\n${description.trim()}'
        : header;

    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.createCommit,
      data: {
        'summary': summary,
        'description': description,
        'type': type,
        'scope': scope,
        'message': fullMessage,
        'hunkIds': hunks.map((h) => h.id).toList(),
        'hunks': hunks.map((h) => h.toJson()).toList(),
        'metadataFiles': metadataFiles,
        'metadataFileHashes': metadataFileHashes,
      },
    );
    return response.data ?? <String, dynamic>{};
  }

  @override
  Future<List<Map<String, dynamic>>> splitCommit({
    required String commitId,
    required List<List<DiffHunk>> partitionedHunks,
    required String newSliceTitle,
  }) async {
    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.splitCommit,
      data: {
        'commit_id': commitId,
        'commitId': commitId,
        'new_slice_title': newSliceTitle,
        'partitions': partitionedHunks
            .map((list) => list.map((h) => h.toJson()).toList())
            .toList(),
      },
    );
    return extractMapList(
      response.data,
      const ['commits', 'slices', 'units', 'stack', 'stagedAtomicStack'],
    );
  }

  @override
  Future<Map<String, dynamic>> rebaseStack(
    List<String> orderedCommitIds, {
    required bool dryRun,
    String? baseBranch,
    String? confirmationToken,
  }) async {
    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.rebase,
      data: {
        'ordered_commit_ids': orderedCommitIds,
        'dry_run': dryRun,
        if (baseBranch?.trim().isNotEmpty == true) 'base_branch': baseBranch,
        if (confirmationToken?.isNotEmpty == true)
          'confirmation_token': confirmationToken,
      },
    );
    return response.data ?? <String, dynamic>{};
  }

  @override
  Future<void> pushStack({
    required List<String> commitIds,
    required bool openDraftPrs,
  }) async {
    var selectedIds = commitIds;
    if (selectedIds.isEmpty) {
      final state = await getWorkspaceState();
      selectedIds = extractMapList(
        state,
        const ['stagedAtomicStack', 'commits', 'stack'],
      )
          .map((unit) => unit['id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      if (selectedIds.isEmpty) return;
    }
    final previewResponse = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.pushStack,
      data: {
        'commit_ids': selectedIds,
        'dry_run': true,
      },
    );
    final preview = previewResponse.data;
    if (preview == null || preview['dryRun'] != true) {
      throw StateError('The daemon did not return a publish review plan.');
    }
    final planned = preview['planned'];
    if (planned is! List) {
      throw StateError('The daemon returned an invalid publish review plan.');
    }
    final expectedCommits = <String, Map<String, String>>{};
    for (final raw in planned.whereType<Map<dynamic, dynamic>>()) {
      final row = Map<String, dynamic>.from(raw);
      final id = row['id']?.toString().trim() ?? '';
      final branch = row['branch']?.toString().trim() ?? '';
      final sha = row['sha']?.toString().trim() ?? '';
      if (row['blockedReason'] != null ||
          id.isEmpty ||
          branch.isEmpty ||
          sha.isEmpty ||
          expectedCommits.containsKey(id)) {
        final reason = row['blockedReason']?.toString().trim();
        throw StateError(reason?.isNotEmpty == true
            ? reason!
            : 'The daemon returned an incomplete publish review plan.');
      }
      expectedCommits[id] = {'branch': branch, 'sha': sha};
    }
    if (expectedCommits.length != planned.length ||
        expectedCommits.length != selectedIds.length ||
        selectedIds.any((id) => !expectedCommits.containsKey(id))) {
      throw StateError(
          'The daemon returned an incomplete publish review plan.');
    }
    await apiClient.post<void>(
      ApiEndpoints.pushStack,
      data: {
        'commit_ids': selectedIds,
        'expected_commits': expectedCommits,
        'open_draft_prs': openDraftPrs,
        'draft': openDraftPrs,
        'create_prs': true,
      },
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getLlmProviders() async {
    try {
      final response = await apiClient.get<Map<String, dynamic>>(
        ApiEndpoints.providers,
      );
      final clis = response.data?['localClis'];
      return [
        ...extractMapList(response.data, const ['providers']),
        if (clis is List &&
            clis
                .whereType<Map<String, dynamic>>()
                .any((cli) => cli['id'] == 'codex' && cli['installed'] == true))
          {
            'id': 'codex-chatgpt',
            'name': 'ChatGPT via Codex',
            'provider': 'codex_cli',
            'model': 'codex',
            'isConfigured': true,
          },
      ];
    } catch (e) {
      debugPrint('Failed to fetch LLM providers: $e');
      return [];
    }
  }

  @override
  Future<List<Map<String, dynamic>>> refineStackWithAi({
    required List<FileDiff> diffs,
    required LlmProviderConfig provider,
    String? additionalContext,
    String? baseBranch,
  }) async {
    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.refineStack,
      data: {
        'provider_id': provider.id,
        'preferred_model':
            provider.modelId.isNotEmpty ? provider.modelId : provider.id,
        'additional_context': additionalContext,
        'prompt': additionalContext,
        if (baseBranch != null && baseBranch.trim().isNotEmpty)
          'base_ref': baseBranch.trim(),
        'diffs': diffs
            .map((f) => {
                  'filePath': f.filePath,
                  'hunks': f.hunks.map((h) => h.toJson()).toList(),
                })
            .toList(),
        'hunks': diffs.expand((d) => d.hunks).map((h) => h.toJson()).toList(),
      },
      options: Options(receiveTimeout: const Duration(seconds: 185)),
    );
    return extractMapList(
      response.data,
      const [
        'refined_commits',
        'stack',
        'commits',
        'stagedAtomicStack',
        'stagedSlices',
        'active_stack',
      ],
    );
  }

  @override
  Future<Map<String, dynamic>> generateConventionalCommit({
    required List<DiffHunk> hunks,
    required LlmProviderConfig provider,
  }) async {
    final response = await apiClient.post<Map<String, dynamic>>(
      ApiEndpoints.llmCommitMessage,
      data: {
        'provider_id': provider.id,
        'hunks': hunks.map((h) => h.toJson()).toList(),
      },
    );
    final data = response.data ?? <String, dynamic>{};
    if (data['summary'] is String && (data['summary'] as String).isNotEmpty) {
      return data;
    }

    final rawHeader =
        (data['conventionalHeader'] ?? data['title'] ?? '').toString().trim();
    if (rawHeader.isEmpty) {
      return data;
    }

    final parsed = _parseConventionalHeader(rawHeader);
    final bullets = data['bodyBullets'] is List
        ? (data['bodyBullets'] as List).map((e) => e.toString()).join('\n')
        : null;

    return <String, dynamic>{
      ...data,
      'type': data['type'] ?? parsed.type,
      if (data['scope'] != null || parsed.scope != null)
        'scope': data['scope'] ?? parsed.scope,
      'summary': parsed.summary,
      if (data['description'] != null || bullets != null)
        'description': data['description'] ?? bullets ?? '',
    };
  }

  ({String type, String? scope, String summary}) _parseConventionalHeader(
    String header,
  ) {
    final match =
        RegExp(r'^([a-zA-Z]+)(?:\(([^)]+)\))?:\s*(.+)$').firstMatch(header);
    if (match != null) {
      return (
        type: match.group(1) ?? 'feat',
        scope: match.group(2),
        summary: match.group(3) ?? header,
      );
    }
    return (type: 'feat', scope: null, summary: header);
  }
}
