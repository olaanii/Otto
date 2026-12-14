import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/network/sse_client.dart';
import 'package:otto_frontend/data/datasources/daemon_rest_datasource.dart';
import 'package:otto_frontend/data/datasources/daemon_sse_datasource.dart';
import 'package:otto_frontend/data/repositories/git_repository_impl.dart';

class _RefreshOrderDataSource implements IDaemonRestDataSource {
  final calls = <String>[];
  var diffWasAnalyzed = false;

  @override
  Future<Map<String, dynamic>> analyzeDiff({String? baseRef, bool staged = false}) async {
    calls.add('analyze');
    diffWasAnalyzed = true;
    return {'diff': ''};
  }

  @override
  Future<Map<String, dynamic>> getWorkspaceState() async {
    calls.add('state');
    final sliceId = diffWasAnalyzed ? 'current-slice' : 'stale-slice';
    return {
      'current_branch': 'feature/current',
      'stagedAtomicStack': [
        {
          'id': sliceId,
          'summary': 'slice from the current diff',
          'branchName': 'otto/current',
          'changedFiles': ['lib/current.dart'],
          'additions': 12,
        },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopSseDataSource implements IDaemonSseDataSource {
  @override
  Stream<SseEvent> get eventStream => const Stream<SseEvent>.empty();

  @override
  void disconnect() {}
}

void main() {
  test('fetches the stack after analyzing the current repository diff',
      () async {
    final rest = _RefreshOrderDataSource();
    final repository = GitRepositoryImpl(
      restDataSource: rest,
      sseDataSource: _NoopSseDataSource(),
    );

    final workspace = await repository.fetchWorkspaceState();

    expect(rest.calls, ['analyze', 'state']);
    expect(workspace.currentBranch, 'feature/current');
    expect(workspace.stackGraph.commits, hasLength(1));
    expect(workspace.stackGraph.commits.single.id, 'current-slice');
  });
}
