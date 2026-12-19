import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/rebase_canvas_provider.dart';
import '../../providers/workspace_provider.dart';

typedef GitCommandRunner = Future<ProcessResult> Function(
    List<String> arguments, String workingDirectory);

class _RecoveryPoint {
  const _RecoveryPoint({
    required this.id,
    required this.sha,
    required this.branch,
    required this.label,
    required this.detail,
  });

  final String id;
  final String sha;
  final String branch;
  final String label;
  final String detail;
}

enum _RecoveryScreen { list, selected, restored, error, blocked }

/// Shows fetched remote divergence and rebase outcomes for the current repo.
class WindowsSyncRebaseOutcomes extends ConsumerStatefulWidget {
  const WindowsSyncRebaseOutcomes({
    super.key,
    this.gitCommandRunner,
    this.onOpenRebase,
    this.onOpenWorkingChanges,
    this.onReviewUpdatedStack,
  });

  @visibleForTesting
  final GitCommandRunner? gitCommandRunner;
  final VoidCallback? onOpenRebase;
  final VoidCallback? onOpenWorkingChanges;
  final VoidCallback? onReviewUpdatedStack;

  @override
  ConsumerState<WindowsSyncRebaseOutcomes> createState() =>
      _WindowsSyncRebaseOutcomesState();
}

class _RemoteComparison {
  const _RemoteComparison({
    required this.localBranch,
    required this.upstream,
    required this.ahead,
    required this.behind,
    required this.commits,
    required this.conflicts,
  });

  final String upstream;
  final String localBranch;
  final int ahead;
  final int behind;
  final List<String> commits;
  final List<String> conflicts;

  bool get diverged => ahead > 0 && behind > 0;
  bool get hasConflict => conflicts.isNotEmpty;
  bool get inSync => ahead == 0 && behind == 0;
}

class _WindowsSyncRebaseOutcomesState
    extends ConsumerState<WindowsSyncRebaseOutcomes> {
  static const _canvas = Color(0xff202020);
  static const _panel = Color(0xff2b2b2b);
  static const _border = Color(0xff383838);
  static const _text = Color(0xfff3f3f3);
  static const _muted = Color(0xffb3b3b3);
  static const _accent = Color(0xff60cdff);
  static const _warning = Color(0xfffce100);

  _RemoteComparison? _comparison;
  bool _loading = true;
  bool _fetching = false;
  _RecoveryScreen? _recoveryScreen;
  List<_RecoveryPoint> _recoveryPoints = const [];
  _RecoveryPoint? _selectedRecoveryPoint;
  bool _loadingRecoveryPoints = false;
  int _dirtyRecoveryChangeCount = 0;
  String? _recoveryMessage;
  String? _error;
  bool _externalRebaseInProgress = false;
  bool _externalRebaseCompleted = false;
  String? _rebasingBranch;
  List<String> _externalRebaseConflicts = const [];

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => _inspectRemote(fetch: false));
  }

  Future<ProcessResult> _runGit(
      List<String> arguments, String workingDirectory) {
    return widget.gitCommandRunner?.call(arguments, workingDirectory) ??
        Process.run('git', arguments, workingDirectory: workingDirectory);
  }

  Future<ProcessResult> _requiredGit(
      List<String> arguments, String repository) async {
    final result = await _runGit(arguments, repository);
    if (result.exitCode != 0) {
      final message = result.stderr.toString().trim();
      throw _GitInspectionException(
        message.isEmpty ? 'Git could not inspect the remote branch.' : message,
      );
    }
    return result;
  }

  Future<void> _inspectRemote({required bool fetch}) async {
    final repository = ref.read(workspaceProvider).repositoryPath;
    if (repository.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Choose a repository before checking its remote branch.';
        _comparison = null;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _loading = !fetch;
        _fetching = fetch;
        _error = null;
      });
    }

    try {
      final localStatus =
          (await _requiredGit(['status', '--branch', '--long'], repository))
              .stdout
              .toString();
      final rebaseInProgress = RegExp(
        r'(?:interactive )?rebase in progress|you are currently rebasing',
        caseSensitive: false,
      ).hasMatch(localStatus);
      if (rebaseInProgress) {
        final rebasingBranch = RegExp(r"rebasing branch '(.+)' on '")
            .firstMatch(localStatus)
            ?.group(1);
        final conflicts = (await _requiredGit([
          'diff',
          '--name-only',
          '--diff-filter=U',
        ], repository))
            .stdout
            .toString()
            .split('\n')
            .map((path) => path.trim())
            .where((path) => path.isNotEmpty)
            .toList();
        if (!mounted ||
            ref.read(workspaceProvider).repositoryPath != repository) return;
        if (!_externalRebaseInProgress) {
          await ref.read(workspaceProvider.notifier).refreshWorkspace();
        }
        if (!mounted ||
            ref.read(workspaceProvider).repositoryPath != repository) return;
        setState(() {
          _rebasingBranch = rebasingBranch;
          _externalRebaseInProgress = true;
          _externalRebaseCompleted = false;
          _externalRebaseConflicts = conflicts;
          _loading = false;
          _fetching = false;
          _comparison = null;
          _error = null;
        });
        return;
      }
      if (_externalRebaseInProgress) {
        if (!mounted ||
            ref.read(workspaceProvider).repositoryPath != repository) return;
        await ref.read(workspaceProvider.notifier).refreshWorkspace();
        if (!mounted ||
            ref.read(workspaceProvider).repositoryPath != repository) return;
        setState(() {
          _rebasingBranch = null;
          _externalRebaseInProgress = false;
          _externalRebaseCompleted = true;
          _externalRebaseConflicts = const [];
          _loading = false;
          _fetching = false;
          _comparison = null;
          _error = null;
        });
        return;
      }

      final branch =
          (await _requiredGit(['branch', '--show-current'], repository))
              .stdout
              .toString()
              .trim();
      if (branch.isEmpty) {
        throw const _GitInspectionException(
            'The current repository has no checked-out branch.');
      }

      final upstream = (await _requiredGit([
        'rev-parse',
        '--abbrev-ref',
        '--symbolic-full-name',
        '@{upstream}',
      ], repository))
          .stdout
          .toString()
          .trim();
      final remote = (await _requiredGit(
              ['config', '--get', 'branch.$branch.remote'], repository))
          .stdout
          .toString()
          .trim();
      if (remote.isEmpty || remote == '.') {
        throw const _GitInspectionException(
            'This branch does not track a remote branch yet.');
      }

      if (fetch) {
        await _requiredGit(['fetch', '--prune', remote], repository);
      }

      final counts = (await _requiredGit([
        'rev-list',
        '--left-right',
        '--count',
        'HEAD...$upstream',
      ], repository))
          .stdout
          .toString()
          .trim()
          .split(RegExp(r'\s+'));
      if (counts.length != 2) {
        throw const _GitInspectionException(
            'Git returned an unreadable local and remote commit count.');
      }

      final history = (await _requiredGit([
        'log',
        '--oneline',
        '--left-right',
        '--decorate',
        '--no-renames',
        'HEAD...$upstream',
      ], repository))
          .stdout
          .toString()
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      final conflictList = (await _requiredGit([
        'diff',
        '--name-only',
        '--diff-filter=U',
      ], repository))
          .stdout
          .toString()
          .split('\n')
          .map((path) => path.trim())
          .where((path) => path.isNotEmpty)
          .toList();

      if (!mounted) return;
      setState(() {
        _comparison = _RemoteComparison(
          localBranch: branch,
          upstream: upstream,
          ahead: int.tryParse(counts[0]) ?? 0,
          behind: int.tryParse(counts[1]) ?? 0,
          commits: history,
          conflicts: conflictList,
        );
        _loading = false;
        _fetching = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _fetching = false;
        _error = error is _GitInspectionException
            ? error.message
            : 'Could not refresh the remote branch: $error';
      });
    }
  }

  Future<void> _reviewDivergence(_RemoteComparison comparison) async {
    final shouldRebase = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _panel,
        title: const Text('Review divergence',
            style: TextStyle(fontFamily: 'Inter', color: _text)),
        content: SizedBox(
          width: (MediaQuery.sizeOf(dialogContext).width - 48)
              .clamp(0.0, 480.0)
              .toDouble(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  '${comparison.ahead} local commits and ${comparison.behind} remote commits',
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 13, color: _muted)),
              const SizedBox(height: 14),
              for (final commit in comparison.commits.take(10))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(commit,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          color: _text)),
                ),
              if (comparison.commits.length > 10)
                Text('+ ${comparison.commits.length - 10} more commits',
                    style: const TextStyle(
                        fontFamily: 'Inter', fontSize: 11, color: _muted)),
              const SizedBox(height: 12),
              Text('Remote: ${comparison.upstream}',
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: const Color(0xff101820),
            ),
            child: const Text('Open rebase'),
          ),
        ],
      ),
    );
    if (shouldRebase == true) widget.onOpenRebase?.call();
  }

  Future<void> _loadRecoveryPoints() async {
    final repository = ref.read(workspaceProvider).repositoryPath;
    if (mounted) {
      setState(() {
        _recoveryScreen = _RecoveryScreen.list;
        _loadingRecoveryPoints = true;
        _recoveryMessage = null;
        _selectedRecoveryPoint = null;
      });
    }
    if (repository.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loadingRecoveryPoints = false;
        _recoveryPoints = const [];
        _recoveryMessage =
            'Choose a repository before viewing recovery points.';
        _recoveryScreen = _RecoveryScreen.error;
      });
      return;
    }

    try {
      final branch =
          (await _requiredGit(['branch', '--show-current'], repository))
              .stdout
              .toString()
              .trim();
      if (branch.isEmpty) {
        throw const _GitInspectionException(
            'Recovery points are only available on a checked-out branch.');
      }

      final points = <_RecoveryPoint>[];
      final reflog = await _runGit(
          ['reflog', 'show', '--format=%H%x09%gs', branch], repository);
      final branchKey = _recoveryBranchKey(branch);
      final refs = await _runGit([
        'for-each-ref',
        '--format=%(refname)%09%(objectname)%09%(subject)',
        'refs/otto/recovery/$branchKey',
      ], repository);
      if (refs.exitCode == 0) {
        for (final line in refs.stdout.toString().split('\n')) {
          final fields = line.trim().split('\t');
          if (fields.length < 2 || fields[1].isEmpty) continue;
          final ref = fields[0];
          final sha = fields[1];
          final suffix = ref.split('/').last;
          final role = suffix.endsWith('-restore-target')
              ? 'Restore target'
              : 'Before restore';
          points.add(_RecoveryPoint(
            id: ref,
            sha: sha,
            branch: branch,
            label: '$role · $branch',
            detail:
                'Local recovery point · ${sha.substring(0, sha.length.clamp(0, 7).toInt())}${fields.length > 2 && fields[2].isNotEmpty ? ' · ${fields[2]}' : ''}',
          ));
        }
      }

      // ORIG_HEAD is the pre-rebase branch tip only until a later Git reset or
      // merge rewrites it. Once Otto has persistent recovery refs, prefer those
      // entries and never relabel a newer ORIG_HEAD as the old snapshot.
      if (points.isEmpty &&
          reflog.exitCode == 0 &&
          reflog.stdout.toString().toLowerCase().contains('rebase')) {
        final origHead =
            await _runGit(['rev-parse', '--verify', 'ORIG_HEAD'], repository);
        final sha =
            origHead.exitCode == 0 ? origHead.stdout.toString().trim() : '';
        if (sha.isNotEmpty) {
          final metadata = await _runGit(
              ['show', '-s', '--format=%H%x09%s%x09%ci', sha], repository);
          if (metadata.exitCode == 0) {
            final fields = metadata.stdout.toString().trim().split('\t');
            if (fields.length >= 3) {
              points.add(_RecoveryPoint(
                id: 'orig-head:$sha',
                sha: fields[0],
                branch: branch,
                label: 'Before rebase · $branch',
                detail: 'Local recovery point · ${fields[1]} · ${fields[2]}',
              ));
            }
          }
        }
      }

      final unique = <String, _RecoveryPoint>{};
      for (final point in points) {
        unique.putIfAbsent(point.sha, () => point);
      }
      if (!mounted) return;
      setState(() {
        _recoveryPoints = unique.values.toList();
        _loadingRecoveryPoints = false;
        _recoveryScreen = _RecoveryScreen.list;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _recoveryPoints = const [];
        _loadingRecoveryPoints = false;
        _recoveryMessage = error is _GitInspectionException
            ? error.message
            : 'Could not read local recovery points: $error';
        _recoveryScreen = _RecoveryScreen.error;
      });
    }
  }

  String _recoveryBranchKey(String branch) =>
      base64Url.encode(utf8.encode(branch)).replaceAll('=', '');

  Future<void> _reviewSelectedRecoveryPoint() async {
    final point = _selectedRecoveryPoint;
    if (point == null) return;
    setState(() => _recoveryScreen = _RecoveryScreen.selected);
  }

  Future<void> _confirmRestoreRecoveryPoint() async {
    final point = _selectedRecoveryPoint;
    if (point == null) return;
    final shouldRestore = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _panel,
        title: const Text('Restore the pre-rebase snapshot?',
            style: TextStyle(fontFamily: 'Inter', color: _text)),
        content: SizedBox(
          width: (MediaQuery.sizeOf(dialogContext).width - 48)
              .clamp(0.0, 476.0)
              .toDouble(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'This replaces local ${point.branch} with the recovery point from before the rebase.',
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted)),
              SizedBox(height: 14),
              Text('Replaces · current local branch and later commits',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 11, color: _muted)),
              Text('Keeps · saved recovery point and all remote branches',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 11, color: _muted)),
              Text('Uncommitted changes must be saved before restoring',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 11, color: _muted)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: const Color(0xff101820),
            ),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (shouldRestore == true && mounted) await _restoreRecoveryPoint(point);
  }

  Future<void> _restoreRecoveryPoint(_RecoveryPoint point) async {
    final repository = ref.read(workspaceProvider).repositoryPath;
    if (repository.isEmpty) {
      setState(() {
        _recoveryMessage =
            'Choose a repository before restoring a recovery point.';
        _recoveryScreen = _RecoveryScreen.error;
      });
      return;
    }
    setState(() {
      _loadingRecoveryPoints = true;
      _recoveryMessage = null;
    });
    try {
      final status = await _requiredGit(
          ['status', '--porcelain', '--untracked-files=all'], repository);
      final dirtyEntries = status.stdout
          .toString()
          .split('\n')
          .where((entry) => entry.trim().isNotEmpty)
          .toList();
      if (dirtyEntries.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _loadingRecoveryPoints = false;
          _recoveryScreen = _RecoveryScreen.blocked;
          _dirtyRecoveryChangeCount = dirtyEntries.length;
          _recoveryMessage =
              'Commit or stash your work outside this dialog, then return and review the restore again.';
        });
        return;
      }

      final branch =
          (await _requiredGit(['branch', '--show-current'], repository))
              .stdout
              .toString()
              .trim();
      if (branch != point.branch) {
        throw _GitInspectionException(
            'The recovery point belongs to ${point.branch}, but the current branch is ${branch.isEmpty ? 'detached' : branch}.');
      }
      await _requiredGit(
          ['cat-file', '-e', '${point.sha}^{commit}'], repository);
      final currentHead =
          (await _requiredGit(['rev-parse', 'HEAD'], repository))
              .stdout
              .toString()
              .trim();
      final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
      final recoveryRoot =
          'refs/otto/recovery/${_recoveryBranchKey(point.branch)}/$stamp';

      // Preserve both the current tip and the requested restore target before
      // moving the local branch. Remote refs are never changed by this flow.
      await _requiredGit([
        'update-ref',
        '--create-reflog',
        '$recoveryRoot-before-restore',
        currentHead,
      ], repository);
      await _requiredGit([
        'update-ref',
        '--create-reflog',
        '$recoveryRoot-restore-target',
        point.sha,
      ], repository);
      await _requiredGit(['reset', '--hard', point.sha], repository);

      if (!mounted) return;
      setState(() {
        _loadingRecoveryPoints = false;
        _recoveryScreen = _RecoveryScreen.restored;
        _recoveryMessage =
            'Local ${point.branch} was restored and the recovery point kept. Previous checks and agent approvals are now stale.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingRecoveryPoints = false;
        _recoveryScreen = _RecoveryScreen.error;
        _recoveryMessage = error is _GitInspectionException
            ? error.message
            : 'Otto could not restore this snapshot: $error';
      });
    }
  }

  Future<void> _reviewRepositoryStatus() async {
    setState(() => _recoveryScreen = null);
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    await _inspectRemote(fetch: false);
  }

  Widget _buildRecoveryScreen(BuildContext context) {
    final screen = _recoveryScreen!;
    final Widget content;
    if (screen == _RecoveryScreen.list) {
      if (_loadingRecoveryPoints) {
        content = const Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent)),
          SizedBox(height: 12),
          Text('Loading recovery history',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 12, color: _muted)),
        ]);
      } else if (_recoveryPoints.isEmpty) {
        content = _recoveryCard(
          children: [
            Row(children: [
              const Icon(Icons.layers_outlined, size: 16, color: _muted),
              const SizedBox(width: 10),
              const Text('No recovery points',
                  style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: _text)),
            ]),
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.only(left: 26),
              child: Text('Recovery points appear after supported operations.',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted)),
            ),
            const SizedBox(height: 18),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _button('Back to stack', widget.onOpenRebase, primary: true),
              _button('Back to sync', () {
                setState(() => _recoveryScreen = null);
              }),
            ]),
          ],
        );
      } else {
        content = _recoveryCard(
          children: [
            const Icon(Icons.layers_outlined, size: 16, color: _muted),
            const SizedBox(height: 10),
            const Text('Recovery history',
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _text)),
            const SizedBox(height: 6),
            const Text('Select a local recovery point',
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
            const SizedBox(height: 12),
            for (final point in _recoveryPoints)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _selectedRecoveryPoint = point),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: _selectedRecoveryPoint?.id == point.id
                            ? const Color(0xff343b3e)
                            : _panel,
                        border: Border.all(
                          color: _selectedRecoveryPoint?.id == point.id
                              ? _accent
                              : _border,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(point.label,
                              style: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: _text)),
                          const SizedBox(height: 4),
                          Text(point.detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 11,
                                  color: _muted)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            _button(
              'Inspect recovery point',
              _selectedRecoveryPoint == null
                  ? null
                  : _reviewSelectedRecoveryPoint,
              primary: true,
            ),
          ],
        );
      }
    } else if (screen == _RecoveryScreen.selected) {
      content = _recoveryCard(children: [
        const Text('Recovery point selected',
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _text)),
        const SizedBox(height: 8),
        Text(_selectedRecoveryPoint?.label ?? 'Local recovery point',
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _muted)),
        const SizedBox(height: 18),
        _button('Review restore', _confirmRestoreRecoveryPoint, primary: true),
      ]);
    } else if (screen == _RecoveryScreen.blocked) {
      content = _recoveryOutcome(
        title: 'Protect your work before restoring',
        message:
            'Restoring the selected point would replace the local branch. Otto will not restore while uncommitted changes are present.',
        badge: 'RESTORE BLOCKED',
        facts: [
          'Current work · $_dirtyRecoveryChangeCount uncommitted changes · preserved',
          'Target · Local ${_selectedRecoveryPoint?.branch ?? 'branch'} · before rebase recovery point',
          'Remote origin · will not change',
        ],
        actions: [
          _button('View working changes', widget.onOpenWorkingChanges,
              primary: true),
          _button('Back to recovery list', _loadRecoveryPoints),
        ],
      );
    } else if (screen == _RecoveryScreen.restored) {
      content = _recoveryOutcome(
        title: 'Recovery point restored',
        message: _recoveryMessage ??
            'Local branch restored. Remote origin is unchanged.',
        badge: 'RESTORED',
        facts: [
          'Restored · ${_selectedRecoveryPoint?.label ?? 'local snapshot'}',
          'Replaced · local branch and later commits',
          'Preserved · recovery point and remote branches',
          'Previous checks and agent approvals are now stale',
        ],
        actions: [
          _button('Review repository status', _reviewRepositoryStatus,
              primary: true),
          _button('Back to recovery list', _loadRecoveryPoints),
        ],
      );
    } else {
      content = _recoveryOutcome(
        title: 'Couldn’t restore the recovery point',
        message: _recoveryMessage ??
            'Otto could not complete this restore. Inspect repository status before retrying.',
        badge: 'RESTORE ERROR',
        facts: [
          'Recovery point · ${_selectedRecoveryPoint?.label ?? 'local snapshot'}',
          'Current state · inspect before retrying',
          'Next · review repository status',
        ],
        actions: [
          _button('Review repository status', _reviewRepositoryStatus,
              primary: true),
          _button('Back to recovery list', _loadRecoveryPoints),
        ],
      );
    }

    return ColoredBox(
      color: _canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 57,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 34),
            decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: _border))),
            child: const Text('Sync & Recovery',
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 500),
                  child: content,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recoveryCard({required List<Widget> children}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children),
      );

  Widget _recoveryOutcome({
    required String title,
    required String message,
    required String badge,
    required List<String> facts,
    required List<Widget> actions,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _text)),
          const SizedBox(height: 12),
          Text(message,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
          const SizedBox(height: 28),
          _recoveryCard(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: badge == 'RESTORED'
                    ? const Color(0xff174d35)
                    : const Color(0xff593918),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(badge,
                  style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: badge == 'RESTORED'
                          ? const Color(0xff63d6a0)
                          : const Color(0xffffb454))),
            ),
            const SizedBox(height: 14),
            Text(
                badge == 'RESTORED'
                    ? 'Restore complete'
                    : badge == 'RESTORE BLOCKED'
                        ? 'Save your work before restoring'
                        : 'Your work is still where you left it',
                style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _text)),
            const SizedBox(height: 12),
            for (final fact in facts)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(fact,
                    style: const TextStyle(
                        fontFamily: 'Inter', fontSize: 11, color: _text)),
              ),
            const SizedBox(height: 24),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ]),
        ],
      );

  @override
  Widget build(BuildContext context) {
    if (_recoveryScreen != null) return _buildRecoveryScreen(context);
    if (_externalRebaseInProgress || _externalRebaseCompleted) {
      return _buildExternalRebaseOutcome();
    }
    final rebase = ref.watch(rebaseCanvasProvider);
    final comparison = _comparison;
    final hasConflict = comparison?.hasConflict == true ||
        (rebase.errorMessage?.toLowerCase().contains('conflict') ?? false);

    final Widget outcome;
    if (_loading) {
      outcome = _outcomeCard(
        icon: Icons.sync_rounded,
        title: 'Checking remote branch',
        message: 'Reading local and remote commit history.',
        actions: const [],
      );
    } else if (hasConflict) {
      outcome = _outcomeCard(
        icon: Icons.warning_amber_rounded,
        title: 'Sync has conflicts',
        message: 'Resolve conflicts before pushing',
        warning: true,
        actions: [
          _button('View conflicts', widget.onOpenWorkingChanges),
        ],
      );
    } else if (_error?.toLowerCase().contains('no upstream configured') ==
        true) {
      outcome = _outcomeCard(
        icon: Icons.account_tree_outlined,
        title: 'Local branch only',
        message:
            'You can commit locally. Set an upstream branch in Git, then check again to compare changes.',
        actions: [
          _button('Check again',
              _fetching ? null : () => _inspectRemote(fetch: false),
              primary: true),
          _button('Working changes', widget.onOpenWorkingChanges),
        ],
      );
    } else if (_error != null) {
      final previousComparison = comparison;
      final lastKnown = previousComparison == null
          ? ''
          : ' Last checked: ${previousComparison.ahead} local commits and ${previousComparison.behind} remote commits.';
      outcome = _outcomeCard(
        icon: Icons.warning_amber_rounded,
        title: 'Remote status unavailable',
        message: '$_error$lastKnown',
        warning: true,
        actions: [
          _button('Retry', _fetching ? null : () => _inspectRemote(fetch: true),
              primary: true),
          if (rebase.errorMessage != null)
            _button('Open rebase', widget.onOpenRebase),
        ],
      );
    } else if (comparison?.diverged == true) {
      outcome = _outcomeCard(
        icon: Icons.sync_problem_rounded,
        title: 'Remote branch diverged',
        message:
            '${comparison!.ahead} local commits and ${comparison.behind} remote commit${comparison.behind == 1 ? '' : 's'}',
        actions: [
          _button('Review divergence', () => _reviewDivergence(comparison),
              primary: true),
          _refreshButton(),
        ],
      );
    } else if (comparison?.behind case final behind? when behind > 0) {
      outcome = _outcomeCard(
        icon: Icons.cloud_download_outlined,
        title: 'Remote has new commits',
        message:
            'Your branch is behind by $behind commit${behind == 1 ? '' : 's'}.',
        actions: [
          _button('Review divergence', () => _reviewDivergence(comparison!),
              primary: true),
          _refreshButton(),
        ],
      );
    } else {
      outcome = _outcomeCard(
        icon: Icons.check_circle_outline_rounded,
        title: comparison?.inSync == true
            ? 'Remote branch is in sync'
            : (comparison?.ahead ?? 0) > 0
                ? 'Local branch is ahead'
                : 'Check remote status',
        message: comparison == null
            ? 'Review local and remote changes before syncing.'
            : '${comparison.ahead} local commit${comparison.ahead == 1 ? '' : 's'} · ${comparison.behind} remote commit${comparison.behind == 1 ? '' : 's'}',
        actions: [
          _button('Refresh remote',
              _fetching ? null : () => _inspectRemote(fetch: true),
              primary: true),
          _button('Review rebase', widget.onOpenRebase),
        ],
      );
    }

    return ColoredBox(
      color: _canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    outcome,
                    if (!_loading &&
                        _error == null &&
                        comparison != null &&
                        comparison.diverged) ...[
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: _panel,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _border),
                        ),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Branch history',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: _text)),
                              _historyRow('Local · ${comparison.localBranch}',
                                  '${comparison.ahead} ahead'),
                              _historyRow('Remote · ${comparison.upstream}',
                                  '${comparison.behind} incoming'),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: _loadRecoveryPoints,
                                  icon: const Icon(Icons.history, size: 15),
                                  label: const Text('Recovery points'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: _muted,
                                    textStyle: const TextStyle(
                                        fontFamily: 'Inter', fontSize: 11),
                                  ),
                                ),
                              ),
                            ]),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _historyRow(String branch, String count) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(children: [
          Expanded(
              child: SelectableText(branch,
                  style: const TextStyle(color: _muted, fontSize: 13))),
          const SizedBox(width: 12),
          Text(count,
              style: const TextStyle(color: Color(0xff60cdff), fontSize: 13)),
        ]),
      );

  Widget _outcomeCard({
    required IconData icon,
    required String title,
    required String message,
    required List<Widget> actions,
    bool warning = false,
  }) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Icon(icon, size: 16, color: warning ? _warning : _muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _text)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(message,
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12,
                    height: 1.45,
                    color: warning ? _warning : _muted)),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 18),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ],
        ),
      );

  Widget _buildExternalRebaseOutcome() {
    final complete = _externalRebaseCompleted;
    final workspace = ref.watch(workspaceProvider);
    final branch = !complete
        ? (_rebasingBranch ?? 'Rebasing')
        : workspace.verifiedBranch.isNotEmpty
            ? workspace.verifiedBranch
            : workspace.currentBranch;
    final conflicts = _externalRebaseConflicts;
    final conflict = !complete && conflicts.isNotEmpty;
    final title = complete
        ? 'No rebase in progress'
        : conflict
            ? 'Git reports a rebase conflict'
            : 'Git reports a rebase in progress';
    final description = complete
        ? 'The rebase ended or was aborted. Review the current branch before continuing.'
        : 'Otto detected an in-progress rebase after refreshing local Git status.';

    return ColoredBox(
      color: _canvas,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 57,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 34),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: _border)),
          ),
          child: const Text('Sync & Recovery',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 12, color: _muted)),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 848),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        complete
                            ? 'LOCAL GIT · ${workspace.repositoryName.toUpperCase()} / ${branch.toUpperCase()}'
                            : 'LOCAL GIT · ${workspace.repositoryName.toUpperCase()} / ${branch.toUpperCase()}',
                        style: const TextStyle(
                            fontFamily: 'Inter', fontSize: 12, color: _muted)),
                    const SizedBox(height: 24),
                    Text(title,
                        style: const TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                            color: _text)),
                    const SizedBox(height: 8),
                    Text(description,
                        style: const TextStyle(
                            fontFamily: 'Inter', fontSize: 13, color: _muted)),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                          color: _panel,
                          border: Border.all(color: _border),
                          borderRadius: BorderRadius.circular(12)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: complete
                                    ? const Color(0xff174d35)
                                    : const Color(0xff593918),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                complete
                                    ? 'STATUS REFRESHED'
                                    : conflict
                                        ? 'CONFLICT DETECTED'
                                        : 'REBASE IN PROGRESS',
                                style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: complete
                                        ? const Color(0xff6ccb5f)
                                        : _warning),
                              ),
                            ),
                            const SizedBox(height: 16),
                            _externalRebaseFact('Repository',
                                '${workspace.repositoryName} / $branch'),
                            if (complete) ...[
                              _externalRebaseFact('Affected state',
                                  'Previous checks and approvals are stale'),
                              _externalRebaseFact(
                                  'Next step', 'Review the updated stack'),
                              const SizedBox(height: 12),
                              const Text(
                                  'Review the updated order and rerun affected checks before approving or publishing the stack.',
                                  style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 13,
                                      color: _muted)),
                            ] else ...[
                              _externalRebaseFact(
                                'Conflict',
                                conflicts.isEmpty
                                    ? 'No unmerged files reported'
                                    : conflicts.join(', '),
                              ),
                              _externalRebaseFact('Next step',
                                  'Inspect local changes and refresh status'),
                              const SizedBox(height: 12),
                              const Text(
                                  'Resolve or abort in your Git client. Refresh again: when Git reports completion, review the new stack and rerun affected checks.',
                                  style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 13,
                                      color: _muted)),
                            ],
                            const SizedBox(height: 18),
                            Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                children: complete
                                    ? [
                                        _button('Review updated stack',
                                            () async {
                                          await ref
                                              .read(workspaceProvider.notifier)
                                              .refreshWorkspace();
                                          widget.onReviewUpdatedStack?.call();
                                          if (mounted &&
                                              widget.onReviewUpdatedStack ==
                                                  null) {
                                            setState(() =>
                                                _externalRebaseCompleted =
                                                    false);
                                            await _inspectRemote(fetch: false);
                                          }
                                        }, primary: true),
                                        _button('Back to Sync', () {
                                          setState(() =>
                                              _externalRebaseCompleted = false);
                                          _inspectRemote(fetch: false);
                                        }),
                                      ]
                                    : [
                                        _button(
                                            'Refresh Git status',
                                            _loading || _fetching
                                                ? null
                                                : () => _inspectRemote(
                                                    fetch: false),
                                            primary: true),
                                      ]),
                          ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _externalRebaseFact(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 125,
              child: Text(label,
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted))),
          Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _text))),
        ]),
      );

  Widget _button(String label, VoidCallback? onPressed,
          {bool primary = false}) =>
      SizedBox(
        height: 36,
        child: primary
            ? FilledButton(
                onPressed: onPressed,
                style: FilledButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: const Color(0xff101820),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
                child: Text(label,
                    style: const TextStyle(fontFamily: 'Inter', fontSize: 12)),
              )
            : OutlinedButton(
                onPressed: onPressed,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _text,
                  side: const BorderSide(color: _border),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
                child: Text(label,
                    style: const TextStyle(fontFamily: 'Inter', fontSize: 12)),
              ),
      );

  Widget _refreshButton() => _button(
        _fetching ? 'Refreshing remote…' : 'Refresh remote',
        _fetching ? null : () => _inspectRemote(fetch: true),
      );
}

class _GitInspectionException implements Exception {
  const _GitInspectionException(this.message);
  final String message;
}
