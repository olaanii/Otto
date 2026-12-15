import 'desktop_controls.dart' as desk;
import 'dart:async';
import 'dart:convert';
import '../../../domain/usecases/group_local_changes.dart';
import '../../../domain/usecases/workspace_review_request.dart';
import 'package:flutter/material.dart';
import 'check_status_text.dart';
import 'plan_review.dart';
import 'plan_checks.dart';
import 'proposal_order.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/local_prompt_session_history.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/usecases/resolve_proposal_hunks.dart';
import '../../providers/llm_selector_provider.dart';
import '../../providers/workspace_provider.dart';
import '../../widgets/commit_validation_state.dart';

/// Creates a reviewable proposal; it never stages or commits changes.
class WindowsPlanJourney extends ConsumerStatefulWidget {
  const WindowsPlanJourney(
      {super.key,
      required this.repositoryPath,
      required this.initialInstructions,
      required this.baseBranch,
      required this.currentBranch,
      this.reopenedPrompt = false,
      this.promptSessionId,
      this.selectedScopeSnapshot,
      this.onSelectedScopeChanged,
      this.onLifecycleEvent,
      this.onPlanStatus,
      this.checkRunner = const SliceCheckRunner(),
      this.onBackToStack,
      required this.onKeepWorking,
      this.onReviewSlicingRules,
      required this.onApproveCommit});
  final String repositoryPath;
  final String initialInstructions;
  final String? baseBranch;
  final String currentBranch;
  final bool reopenedPrompt;
  final String? promptSessionId;
  final LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot;
  final ValueChanged<LocalPromptSelectedScopeSnapshot?>? onSelectedScopeChanged;
  final ValueChanged<AgentChatLifecycleEvent>? onLifecycleEvent;
  final SliceCheckRunner checkRunner;
  final ValueChanged<String?>? onPlanStatus;
  final VoidCallback? onBackToStack;
  final VoidCallback onKeepWorking;
  final VoidCallback? onReviewSlicingRules;
  final Future<AtomicCommitUnit?> Function({
    required AtomicCommitUnit commit,
    required List<DiffHunk> hunks,
  }) onApproveCommit;
  @override
  ConsumerState<WindowsPlanJourney> createState() => _WindowsPlanJourneyState();
}

class _WindowsPlanJourneyState extends ConsumerState<WindowsPlanJourney> {
  static String _fileCount(int count) => count == 1 ? '1 file' : '$count files';

  late final TextEditingController _instructions;
  bool _attempted = false;
  bool _editing = true;
  bool _running = false;
  bool _committing = false;
  bool _runningChecks = false;
  bool _live = false;
  bool _reviewOpen = false;

  Future<void> _orderPlan() async {
    if (_reviewOpen || _runningChecks || _committing) return;
    final before = _proposal;
    final snapshot = _snapshot;
    _reviewOpen = true;
    _regroup?.cancel();
    try {
      final ids = await editProposalOrder(context,
          [for (final item in before) _messageOverrides[item.id] ?? item]);
      if (!mounted || ids == null || before != _proposal) return;
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (!mounted || before != _proposal) return;
      final fresh = ref.read(workspaceProvider);
      if (fresh.isLoading ||
          fresh.errorMessage != null ||
          workingSnapshotSignature(fresh) != snapshot) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Plan could not be verified. Order left unchanged.')));
        return;
      }
      final items = {for (final c in before) c.id: c};
      setState(() {
        _proposal = [for (final id in ids) items[id]!];
        _stopLive();
      });
    } finally {
      _reviewOpen = false;
    }
  }

  PlanChecks? _planChecks;
  bool get _planBusy => _planChecks?.running == true;

  void _publishStatus(String? message) {
    final notify = widget.onPlanStatus;
    // Workspace refreshes and disposal can occur during the shell build.
    if (notify != null) scheduleMicrotask(() => notify(message));
  }

  void _clearPlanChecks() {
    if (_planChecks != null) _publishStatus(null);
    _planChecks?.dispose();
    _planChecks = null;
  }

  SliceCheckResult? _sliceResult(String id) {
    if (_checkResultSliceId == id && _checkResult != null) return _checkResult;
    final checks = _planChecks?.result;
    if (checks == null) return null;
    final required = _proposalHunks[id]!
        .map((h) => h.filePath.replaceAll('\\', '/'))
        .where((f) => f.endsWith('_test.go') || f.endsWith('_test.dart'))
        .toSet();
    if (required.isEmpty) return null;
    final covered =
        checks.checkedFiles.map((f) => f.replaceAll('\\', '/')).toSet();
    return covered.containsAll(required) ? checks : null;
  }

  Future<void> _reviewPlan() async {
    if (_reviewOpen || _runningChecks || _committing) return;
    final snapshot = _snapshot;
    final session = widget.promptSessionId;
    final workspace = ref.read(workspaceProvider);
    final commits = [for (final c in _proposal) _messageOverrides[c.id] ?? c];
    final membership = _proposalHunks;
    final version = _requestVersion;
    Future<bool> verify() async {
      if (!mounted ||
          widget.promptSessionId != session ||
          version != _requestVersion) {
        return false;
      }
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (!mounted ||
          widget.promptSessionId != session ||
          version != _requestVersion) {
        return false;
      }
      final fresh = ref.read(workspaceProvider);
      return !fresh.isLoading &&
          fresh.errorMessage == null &&
          workingSnapshotSignature(fresh) == snapshot;
    }

    if (_planChecks?.stale == true && !_planBusy) _clearPlanChecks();
    final checks = _planChecks ??= PlanChecks(
      repository: widget.repositoryPath,
      runner: widget.checkRunner,
      verify: verify,
    )..addListener(() {
        if (!mounted) return;
        final current = _planChecks!;
        _publishStatus(current.stale
            ? 'Working tree changed. Review the plan again.'
            : current.running
                ? 'Checking the working tree…'
                : current.result?.summary);
        setState(() {
          if (_planBusy) {
            _checkResult = null;
            _checkResultSliceId = null;
          }
        });
      });
    _reviewOpen = true;
    _regroup?.cancel();
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PlanReview(
          repository: widget.repositoryPath,
          checks: checks,
          commits: commits,
          membership: membership,
          policy: workspace.guardrailPolicy,
          omittedFiles: [
            for (final file in workspace.uncommittedDiffs)
              if (file.hunks.isEmpty) file.filePath,
          ],
          verify: verify,
        ),
      );
    } finally {
      _reviewOpen = false;
    }
  }

  Timer? _regroup;
  Timer? _liveRefresh;

  void _startLive() {
    setState(() => _live = true);
    _refine(local: true);
    // Some local daemon versions only emit events for Otto's own Git actions.
    // Reconcile IDE saves without starting another request during a refresh.
    _liveRefresh?.cancel();
    _liveRefresh = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted ||
          !_live ||
          _reviewOpen ||
          _running ||
          _runningChecks ||
          _committing ||
          ref.read(workspaceProvider).isLoading) {
        return;
      }
      unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
    });
  }

  Future<void> _resumeLocal() async {
    if (_messageOverrides.isNotEmpty || _editingMessageId != null) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace edited commit messages?'),
          content: const Text(
              'Regrouping creates new suggestions. Your files stay unchanged.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace and regroup')),
          ],
        ),
      );
      if (!mounted || discard != true || !_live) return;
    }
    widget.onSelectedScopeChanged?.call(null);
    await _refine(local: true);
  }

  void _stopLive() {
    _liveRefresh?.cancel();
    _regroup?.cancel();
    _live = false;
  }

  void _scheduleLocal(WorkspaceState? previous, WorkspaceState next) {
    if (_planChecks != null && _snapshot != workingSnapshotSignature(next)) {
      _planChecks!.invalidate();
    }
    if (!_live || previous == null) return;
    if (previous.repositoryPath != next.repositoryPath ||
        previous.verifiedBranch != next.verifiedBranch ||
        previous.currentBranch != next.currentBranch) {
      setState(_stopLive);
      return;
    }
    if (workingSnapshotSignature(previous) == workingSnapshotSignature(next)) {
      return;
    }
    _regroup?.cancel();
    _regroup = Timer(const Duration(seconds: 2), () {
      if (!mounted ||
          !_live ||
          _reviewOpen ||
          _running ||
          _runningChecks ||
          _committing ||
          _inspectingSlice != null ||
          _selectedSliceId != null ||
          _editingMessageId != null ||
          _messageOverrides.isNotEmpty) {
        return;
      }
      final current = ref.read(workspaceProvider);
      if (current.uncommittedDiffs.isEmpty ||
          _snapshot == workingSnapshotSignature(current)) {
        return;
      }
      _refine(local: true);
    });
  }

  SliceCheckResult? _checkResult;
  String? _checkResultSliceId;
  SliceCheckCancellation? _checkCancellation;
  String? _snapshot;
  List<AtomicCommitUnit> _proposal = const [];
  Map<String, List<DiffHunk>> _proposalHunks = const {};
  final Map<String, AtomicCommitUnit> _messageOverrides = {};
  int? _inspectingSlice;
  String? _selectedSliceId;
  String? _editingMessageId;
  String _messageType = 'feat';
  String _messageScope = '';
  String _messageSummary = '';
  String? _error;
  CommitValidationState? _validationState;
  ({
    String? selectedSliceId,
    int? inspectingSlice,
    String? editingMessageId,
    CommitValidationState? validationState,
    String? error,
  })? _editingReturnState;

  void _beginInstructionEdit() {
    _stopLive();
    if (_editing) return;
    _editingReturnState = (
      selectedSliceId: _selectedSliceId,
      inspectingSlice: _inspectingSlice,
      editingMessageId: _editingMessageId,
      validationState: _validationState,
      error: _error,
    );
    setState(() {
      _error = null;
      _validationState = null;
      _editing = true;
    });
  }

  void _cancelInstructionEdit() {
    final previous = _editingReturnState;
    if (previous == null) return;
    setState(() {
      _editing = false;
      _selectedSliceId = previous.selectedSliceId;
      _inspectingSlice = previous.inspectingSlice;
      _editingMessageId = previous.editingMessageId;
      _validationState = previous.validationState;
      _error = previous.error;
      _editingReturnState = null;
    });
  }

  void _emitLifecycle(
    AgentChatLifecycleKind kind,
    String text, {
    LocalPromptSelectedScopeSnapshot? scope,
    String? action,
  }) {
    widget.onLifecycleEvent?.call(AgentChatLifecycleEvent(
      kind: kind,
      message: LocalPromptMessage(
        role: 'assistant',
        text: text,
        createdAt: DateTime.now(),
        action: action ?? kind.name,
      ),
      selectedScopeSnapshot: scope,
    ));
  }

  @override
  void initState() {
    super.initState();
    _instructions = TextEditingController(text: widget.initialInstructions);
    if (widget.reopenedPrompt || _requestedReview) {
      _scheduleRequest();
    }
  }

  bool get _requestedReview =>
      WorkspaceReviewRequest.matches(widget.initialInstructions);

  int _requestVersion = 0;

  void _scheduleRequest() {
    final version = ++_requestVersion;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || version != _requestVersion) return;
      if (widget.reopenedPrompt) {
        await _reopenPrompt();
        return;
      }
      if (widget.initialInstructions.trim().isEmpty) return;
      if (!_requestedReview) {
        await _refine();
        return;
      }
      final repository = widget.repositoryPath;
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (!mounted || version != _requestVersion) return;
      final fresh = ref.read(workspaceProvider);
      if (fresh.isLoading ||
          fresh.errorMessage != null ||
          _canonicalRepositoryPath(fresh.repositoryPath) !=
              _canonicalRepositoryPath(repository)) {
        setState(() {
          _attempted = true;
          _error =
              'Could not verify the current repository. Refresh Working changes and try again.';
        });
        return;
      }
      await _refine(local: true);
      if (!mounted || version != _requestVersion || _proposal.isEmpty) return;
      await _reviewPlan();
    });
  }

  @override
  void didUpdateWidget(covariant WindowsPlanJourney oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = oldWidget.promptSessionId != widget.promptSessionId;
    final instructionsChanged =
        oldWidget.initialInstructions != widget.initialInstructions;
    final reopenChanged = widget.reopenedPrompt && !oldWidget.reopenedPrompt;
    if (instructionsChanged || sessionChanged || reopenChanged) {
      _running = false;
      _editing = true;
      _stopLive();
      _instructions.text = widget.initialInstructions;
      _error = null;
      _validationState = null;
      _proposal = const [];
      _proposalHunks = const {};
      _selectedSliceId = null;
      _inspectingSlice = null;
      _snapshot = null;
      _clearPlanChecks();
      _checkResult = null;
      _checkResultSliceId = null;
      _runningChecks = false;
      _checkCancellation?.cancel();
      _checkCancellation = null;
      _messageOverrides.clear();
      _editingMessageId = null;
      _editingReturnState = null;
      _scheduleRequest();
    }
  }

  @override
  void dispose() {
    _clearPlanChecks();
    _stopLive();
    _checkCancellation?.cancel();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _runChecks(String sliceId, List<DiffHunk> hunks) async {
    if (_runningChecks || _planBusy) return;
    final version = _requestVersion;
    final proposal = _proposal;
    // Check runs are tied to the proposal snapshot. Refresh the repository
    // before each run (including retries) so a stale in-memory diff cannot
    // silently broaden the selected slice or validate different contents.
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted ||
        version != _requestVersion ||
        proposal != _proposal ||
        _runningChecks ||
        _planBusy) return;
    final currentWorkspace = ref.read(workspaceProvider);
    if (currentWorkspace.isLoading ||
        currentWorkspace.errorMessage != null ||
        _snapshot == null ||
        _snapshot != workingSnapshotSignature(currentWorkspace)) {
      setState(() {
        _checkResultSliceId = sliceId;
        _checkResult = SliceCheckResult(
          status: SliceCheckStatus.unavailable,
          summary:
              'The working snapshot changed. Review the selected slice and analyze it again before running checks.',
          command: '',
          output: '',
          checkedFiles: const [],
        );
      });
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working snapshot changed. Review the selected slice and analyze it again before running checks.',
      );
      return;
    }
    final files = hunks.map((hunk) => hunk.filePath).toSet().toList()..sort();
    final cancellation = SliceCheckCancellation();
    // An explicit retry supersedes any earlier passing plan run.
    _clearPlanChecks();
    setState(() {
      _runningChecks = true;
      _checkResult = null;
      _checkResultSliceId = sliceId;
      _checkCancellation = cancellation;
    });
    _emitLifecycle(
      AgentChatLifecycleKind.checksStarted,
      'Running selected-slice checks for ${files.length} file${files.length == 1 ? '' : 's'}: ${files.join(', ')}.',
    );
    late final SliceCheckResult result;
    try {
      result = await widget.checkRunner.run(
        repositoryPath: widget.repositoryPath,
        changedFiles: files,
        cancellation: cancellation,
      );
    } catch (error) {
      if (!mounted || !identical(_checkCancellation, cancellation)) return;
      setState(() {
        _runningChecks = false;
        _checkCancellation = null;
        _checkResult = SliceCheckResult(
          status: SliceCheckStatus.unavailable,
          summary: 'Selected-slice checks could not be completed: $error',
          command: '',
          output: '$error',
          checkedFiles: const [],
        );
      });
      _emitLifecycle(
        AgentChatLifecycleKind.checksCompleted,
        'Selected-slice checks unavailable: $error',
      );
      return;
    }
    if (!mounted) return;
    if (!identical(_checkCancellation, cancellation)) return;
    setState(() {
      _runningChecks = false;
      _checkCancellation = null;
      _checkResult = result;
    });
    final eventKind = result.status == SliceCheckStatus.stopped
        ? AgentChatLifecycleKind.checksStopped
        : AgentChatLifecycleKind.checksCompleted;
    final outputSummary = [
      'Selected-slice checks ${result.status.name}: ${result.summary}',
      if (result.command.isNotEmpty) 'Command: ${result.command}',
      if (result.checkedFiles.isNotEmpty)
        'Files: ${result.checkedFiles.join(', ')}',
    ].join('\n');
    _emitLifecycle(eventKind, outputSummary);
  }

  void _stopChecks() {
    _checkCancellation?.cancel();
  }

  String _hunkFingerprint(DiffHunk hunk) => jsonEncode([
        hunk.filePath,
        hunk.oldStart,
        hunk.oldLines,
        hunk.newStart,
        hunk.newLines,
        hunk.header,
        for (final line in hunk.lines)
          [
            line.type.name,
            line.content,
            line.oldLineNumber,
            line.newLineNumber,
            line.isSelected,
          ],
      ]);

  List<String> _scopeHunkFingerprints(List<DiffHunk> hunks) =>
      hunks.map(_hunkFingerprint).toList()..sort();

  bool _sameFingerprints(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    final left = [...first]..sort();
    final right = [...second]..sort();
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  String _canonicalRepositoryPath(String path) => path
      .trim()
      .replaceAll('\\', '/')
      .replaceAll(RegExp('/+'), '/')
      .replaceFirst(RegExp(r'/$'), '');

  String _currentBranch(WorkspaceState workspace) =>
      widget.baseBranch ??
      (workspace.verifiedBranch.isNotEmpty
          ? workspace.verifiedBranch
          : workspace.currentBranch);

  Future<void> _reopenPrompt() async {
    final version = _requestVersion;
    // Refresh before comparing or re-running analysis. A reopened scope is only
    // a hint until the repository and the exact saved snapshot are confirmed.
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted || version != _requestVersion) return;
    final savedScope = widget.selectedScopeSnapshot;
    if (savedScope == null) {
      await _refine(local: _requestedReview);
      return;
    }
    final workspace = ref.read(workspaceProvider);
    final sameRepository =
        _canonicalRepositoryPath(savedScope.repositoryPath).toLowerCase() ==
            _canonicalRepositoryPath(workspace.repositoryPath).toLowerCase();
    final sameBranch = savedScope.branch == _currentBranch(workspace);
    final sameSnapshot = savedScope.workingSnapshotFingerprint ==
        workingSnapshotSignature(workspace);
    if (!sameRepository || !sameBranch || !sameSnapshot) {
      setState(() {
        _attempted = true;
        _editing = true;
        _snapshot = savedScope.workingSnapshotFingerprint;
        _error =
            'The working tree changed. Analyze it again before restoring the saved slice.';
      });
      return;
    }
    await _refine(restoreScope: savedScope, local: _requestedReview);
  }

  Future<void> _showTestOutput() async {
    final result = _inspectingSlice == null
        ? _checkResult
        : _sliceResult(_proposal[_inspectingSlice!].id);
    if (result == null) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xff242628),
        title: const Text('Selected slice test output'),
        scrollable: true,
        content: SizedBox(
          width: 680,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (result.failureExcerpt case final excerpt?) ...[
                const Text('First failure',
                    style: TextStyle(color: Color(0xffffb4a9))),
                SelectableText(excerpt,
                    style: const TextStyle(color: Color(0xfff2f5f7))),
                const SizedBox(height: 12),
              ],
              if (result.checkedFiles.isNotEmpty) ...[
                const Text('Test targets',
                    style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xffa8b0b5))),
                const SizedBox(height: 6),
                for (final file in result.checkedFiles)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: SelectableText(
                      file,
                      style: const TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        color: Color(0xfff2f5f7),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: SingleChildScrollView(
                  child: SelectableText(
                    result.output.isEmpty ? result.summary : result.output,
                    style: const TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 12,
                      color: Color(0xfff2f5f7),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _refine({
    bool local = false,
    bool defaults = false,
    LocalPromptSelectedScopeSnapshot? restoreScope,
  }) async {
    if (_running || _planBusy) return;
    _clearPlanChecks();
    if (!local) _stopLive();
    final workspace = ref.read(workspaceProvider);
    if (workspace.uncommittedDiffs.isEmpty) {
      setState(() {
        _attempted = true;
        _error = 'No working tree changes to analyze.';
      });
      _emitLifecycle(
        AgentChatLifecycleKind.analysisFailed,
        'Analysis stopped: no working tree changes to analyze.',
      );
      return;
    }
    final before = workingSnapshotSignature(workspace);
    setState(() {
      _attempted = true;
      _editing = false;
      _running = true;
      _error = null;
      _proposal = const [];
      _proposalHunks = const {};
      _inspectingSlice = null;
      _selectedSliceId = null;
      _messageOverrides.clear();
      _editingMessageId = null;
      _editingReturnState = null;
      _checkResult = null;
      _checkResultSliceId = null;
      _snapshot = before;
    });
    if (!local) {
      _emitLifecycle(
        AgentChatLifecycleKind.analysisStarted,
        defaults
            ? 'Analyzing the working changes with Otto’s default grouping.'
            : 'Analyzing the working changes for: ${_instructions.text.trim()}',
      );
    }
    final version = _requestVersion;
    final results = local
        ? groupLocalChanges(workspace.uncommittedDiffs,
            _currentBranch(workspace), workspace.guardrailPolicy)
        : await ref.read(llmSelectorProvider.notifier).refineUncommittedDiffs(
            instructions: defaults ? null : _instructions.text.trim(),
            baseBranch: widget.baseBranch);
    if (!mounted || version != _requestVersion) return;
    final error = local ? null : ref.read(llmSelectorProvider).errorMessage;
    final after = workingSnapshotSignature(ref.read(workspaceProvider));
    setState(() {
      _running = false;
      if (before != after) {
        _error =
            'The working tree changed during analysis. Review the changes and try again.';
      } else if (error != null) {
        _error = error;
      } else if (results.isEmpty) {
        _error =
            'No commit suggestions were returned. Try different instructions.';
      } else {
        try {
          final proposalHunks =
              resolveProposalHunks(results, workspace.uncommittedDiffs);
          if (restoreScope != null) {
            final matching = results.indexWhere((slice) => _sameFingerprints(
                  _scopeHunkFingerprints(proposalHunks[slice.id] ?? const []),
                  restoreScope.hunkFingerprints,
                ));
            if (matching < 0) {
              _editing = true;
              _proposal = const [];
              _proposalHunks = const {};
              _selectedSliceId = null;
              _error =
                  'The saved slice no longer matches the analyzed hunks. Review the current changes and analyze again before selecting a slice.';
            } else {
              final slice = results[matching];
              final sliceHunks = proposalHunks[slice.id] ?? const <DiffHunk>[];
              _proposalHunks = proposalHunks;
              _proposal = results;
              _selectedSliceId = slice.id;
              _inspectingSlice = null;
              widget.onSelectedScopeChanged?.call(_scopeSnapshot(
                sliceId: slice.id,
                hunks: sliceHunks,
                workspace: ref.read(workspaceProvider),
              ));
            }
          } else {
            _proposalHunks = proposalHunks;
            _proposal = results;
          }
        } on FormatException catch (e) {
          _error = 'Cannot verify the proposed grouping: ${e.message}';
        }
      }
    });
    if (before != after) {
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working tree changed during analysis. Review the changes and try again.',
      );
    } else if (error != null) {
      _emitLifecycle(
        AgentChatLifecycleKind.analysisFailed,
        'Analysis failed: $error',
      );
    } else if (results.isEmpty || _proposal.isEmpty) {
      _emitLifecycle(
        AgentChatLifecycleKind.analysisFailed,
        'Analysis failed: ${_error ?? 'no commit suggestions were returned.'}',
      );
    } else if (!local) {
      final selected =
          _proposal.take(3).map((slice) => slice.conventionalTitle).join(', ');
      final remaining =
          _proposal.length > 3 ? ' and ${_proposal.length - 3} more' : '';
      final scope = _selectedSliceId == null
          ? null
          : _scopeSnapshot(
              sliceId: _selectedSliceId!,
              hunks: _proposalHunks[_selectedSliceId!] ?? const [],
              workspace: ref.read(workspaceProvider),
            );
      _emitLifecycle(
        AgentChatLifecycleKind.analysisCompleted,
        'Analysis proposed ${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'}${selected.isEmpty ? '' : ': $selected$remaining'}.',
        scope: scope,
      );
    }
  }

  LocalPromptSelectedScopeSnapshot _scopeSnapshot({
    required String sliceId,
    required List<DiffHunk> hunks,
    required WorkspaceState workspace,
  }) =>
      LocalPromptSelectedScopeSnapshot(
        repositoryPath: workspace.repositoryPath,
        branch: _currentBranch(workspace),
        workingSnapshotFingerprint: workingSnapshotSignature(workspace),
        sliceId: sliceId,
        hunkFingerprints: _scopeHunkFingerprints(hunks),
      );

  void _selectSlice(AtomicCommitUnit slice, List<DiffHunk> hunks) {
    final workspace = ref.read(workspaceProvider);
    if (_snapshot == null || _snapshot != workingSnapshotSignature(workspace)) {
      setState(() => _error =
          'The working tree changed. Analyze it again before restoring the saved slice.');
      return;
    }
    setState(() {
      _selectedSliceId = slice.id;
      _inspectingSlice = null;
      _error = null;
    });
    final scope = _scopeSnapshot(
      sliceId: slice.id,
      hunks: hunks,
      workspace: workspace,
    );
    widget.onSelectedScopeChanged?.call(scope);
    final files = hunks.map((hunk) => hunk.filePath).toSet().toList()..sort();
    _emitLifecycle(
      AgentChatLifecycleKind.scopeSelected,
      'Selected slice “${slice.conventionalTitle}” with ${hunks.length} hunks across ${files.length} file${files.length == 1 ? '' : 's'}: ${files.join(', ')}.',
      scope: scope,
    );
  }

  Future<void> _approveSelectedSlice() async {
    if (_committing || _selectedSliceId == null) return;
    final workspace = ref.read(workspaceProvider);
    if (_snapshot != workingSnapshotSignature(workspace)) {
      setState(() => _error =
          'The working tree changed. Analyze it again before approving a slice.');
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working tree changed. Analyze it again before approving a slice.',
      );
      return;
    }
    final index = _proposal.indexWhere((slice) => slice.id == _selectedSliceId);
    if (index < 0) return;
    final commit = _messageOverrides[_proposal[index].id] ?? _proposal[index];
    final hunks = _proposalHunks[commit.id] ?? const <DiffHunk>[];
    final files = hunks.map((hunk) => hunk.filePath).toSet().toList()..sort();
    final added = hunks.fold<int>(0, (sum, hunk) => sum + hunk.additionsCount);
    final removed =
        hunks.fold<int>(0, (sum, hunk) => sum + hunk.deletionsCount);
    final candidate = commit.copyWith(
      changedFiles: files,
      additions: added,
      deletions: removed,
    );
    final violations = workspace.guardrailPolicy.validateCommit(candidate);
    if (violations.isNotEmpty) {
      final policy = workspace.guardrailPolicy;
      final validationState = candidate.totalLoc > policy.maxLocPerCommit
          ? CommitValidationState.overLocLimit
          : files.length > policy.maxFilesPerCommit
              ? CommitValidationState.tooManyFiles
              : policy.enforceConventionalCommits &&
                      !policy.allowedCommitTypes
                          .contains(candidate.type.toLowerCase())
                  ? CommitValidationState.invalidPrefix
                  : null;
      setState(() {
        _inspectingSlice = index;
        _validationState = validationState;
        _error =
            'This slice needs changes before it can be committed: ${violations.join('; ')}.';
      });
      return;
    }
    final testFiles = files
        .where(
            (file) => file.endsWith('_test.go') || file.endsWith('_test.dart'))
        .toList(growable: false);
    if (testFiles.isNotEmpty && _sliceResult(commit.id)?.passed != true) {
      setState(() {
        _inspectingSlice = index;
        final checkForThisSlice = _sliceResult(commit.id);
        _validationState = checkForThisSlice == null ||
                checkForThisSlice.status == SliceCheckStatus.unavailable
            ? CommitValidationState.testsUnavailable
            : null;
        _error = checkForThisSlice?.status == SliceCheckStatus.failed ||
                checkForThisSlice?.status == SliceCheckStatus.timedOut ||
                checkForThisSlice?.status == SliceCheckStatus.stopped
            ? 'Selected-slice checks must pass before Otto can offer this commit.'
            : 'Run the selected-slice checks before reviewing the commit.';
      });
      return;
    }
    TextStyle confirmStyle(double size,
            {Color color = const Color(0xfff2f5f7),
            FontWeight weight = FontWeight.w400}) =>
        TextStyle(
            fontFamily: 'Inter',
            fontSize: size,
            color: color,
            fontWeight: weight);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff242628),
        title: Text('Review ${commit.conventionalTitle}',
            style: confirmStyle(18, weight: FontWeight.w600)),
        content: SizedBox(
          width: 460,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Commit branch · ${widget.currentBranch}',
                    style: confirmStyle(12, color: const Color(0xffa8b0b5))),
                if (widget.baseBranch != null &&
                    widget.baseBranch != widget.currentBranch) ...[
                  const SizedBox(height: 4),
                  Text('Planning base · ${widget.baseBranch}',
                      style: confirmStyle(12, color: const Color(0xffa8b0b5))),
                ],
                const SizedBox(height: 8),
                Text('${_fileCount(files.length)} · +$added −$removed lines',
                    style: confirmStyle(12)),
                const SizedBox(height: 10),
                for (final file in files)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(file,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            confirmStyle(12, color: const Color(0xff60cdff))),
                  ),
                const SizedBox(height: 12),
                Text(
                    'Otto will create one local commit from these reviewed hunks. No changes will be pushed.',
                    style: confirmStyle(12, color: const Color(0xffa8b0b5))),
              ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed:
                hunks.isEmpty ? null : () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xff60cdff),
                foregroundColor: const Color(0xff17232a)),
            child: const Text('Commit locally'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final approvedSnapshot = _snapshot;
    setState(() => _committing = true);
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted) return;
    final fresh = ref.read(workspaceProvider);
    if (fresh.isLoading || fresh.errorMessage != null) {
      setState(() {
        _committing = false;
        _error = 'Could not verify the latest changes. No commit was made.';
      });
      return;
    }
    if (_snapshot != approvedSnapshot ||
        _selectedSliceId != commit.id ||
        approvedSnapshot != workingSnapshotSignature(fresh)) {
      _committing = false;
      setState(() => _error =
          'The working tree changed while the approval dialog was open. Analyze it again before committing.');
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working tree changed while the approval dialog was open. Analyze it again before committing.',
      );
      return;
    }
    setState(() => _error = null);
    final created = await widget.onApproveCommit(commit: commit, hunks: hunks);
    if (!mounted) return;
    setState(() => _committing = false);
    if (created == null) {
      _emitLifecycle(
        AgentChatLifecycleKind.commitFailed,
        'Otto could not create this commit. The reviewed changes are still available.',
      );
      setState(() => _error = ref.read(workspaceProvider).errorMessage ??
          'Otto could not create this commit. The reviewed changes are still available.');
      return;
    }
    _emitLifecycle(
      AgentChatLifecycleKind.commitCreated,
      'Created local commit: ${created.conventionalTitle}.',
    );
    widget.onKeepWorking();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(workspaceProvider, _scheduleLocal);
    final workspace = ref.watch(workspaceProvider);
    final llm = ref.watch(llmSelectorProvider);
    final changed =
        _snapshot != null && _snapshot != workingSnapshotSignature(workspace);
    final analyzing = !_editing && _running;
    final needsRefresh = changed && !analyzing;
    final canAnalyze = !_planBusy &&
        !_runningChecks &&
        !_committing &&
        workspace.uncommittedDiffs.isNotEmpty;
    final showProposal =
        !_editing && !analyzing && !changed && _proposal.isNotEmpty;
    final inspecting = showProposal && _inspectingSlice != null;
    final inspected = inspecting ? _proposal[_inspectingSlice!] : null;
    final inspectedCommit = inspected == null
        ? null
        : (_messageOverrides[inspected.id] ?? inspected);
    final inspectedHunks =
        inspecting ? _proposalHunks[inspected!.id]! : const <DiffHunk>[];
    final inspectedCheck =
        inspected == null ? null : _sliceResult(inspected.id);
    final adds =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.additions);
    final dels =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.deletions);
    final summary =
        '${_fileCount(workspace.uncommittedDiffs.length)} · +$adds −$dels';
    final title = needsRefresh
        ? 'Update your commit plan'
        : analyzing
            ? 'Analyzing the working tree'
            : inspecting
                ? 'Inspect slice ${_inspectingSlice! + 1} of ${_proposal.length}'
                : showProposal
                    ? '${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'} proposed'
                    : 'Describe how the changes should be committed';
    final subtitle = needsRefresh
        ? 'Your instructions are preserved. Review the latest changes before approving a commit.'
        : analyzing
            ? '${llm.selectedProvider.name} is reading the current diff and grouping related changes.'
            : inspecting
                ? 'Check the suggested commit message and the changes it will include.'
                : showProposal
                    ? 'Review the grouping before committing. Your working files have not changed.'
                    : 'Otto uses your instructions to group the changes in this working tree.';
    const fg = Color(0xfff2f5f7);
    const muted = Color(0xffa8b0b5);
    const cyan = desk.accent;
    TextStyle style(double n,
            {Color color = fg, FontWeight weight = FontWeight.w400}) =>
        TextStyle(
            fontFamily: 'Inter', fontSize: n, color: color, fontWeight: weight);
    Widget row(String a, String b) => SizedBox(
        height: 34,
        child: Row(children: [
          Expanded(child: Text(a, style: style(13))),
          Flexible(
              child: Text(b,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: style(13)))
        ]));
    Widget action(String label, VoidCallback? callback,
            {bool primary = false}) =>
        desk.SurfaceAction(
            primary: primary, onPressed: callback, child: Text(label));
    return Container(
        color: const Color(0xff16181a),
        child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 16, 28, 24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.reopenedPrompt) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xff26343a),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xff426575)),
                      ),
                      child: Text(
                        'Prompt reopened. Otto verifies the repository and saved scope before analysis; the previous agent conversation is not restored.',
                        style: style(12, color: muted),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(
                      analyzing
                          ? 'SESSION · ANALYZING'
                          : showProposal
                              ? inspecting
                                  ? 'SESSION · SLICE ${_inspectingSlice! + 1} OF ${_proposal.length}'
                                  : 'SESSION · PROPOSAL'
                              : needsRefresh
                                  ? 'SESSION · PLAN OUT OF DATE'
                                  : 'SESSION · NEW STACK',
                      style: style(11, color: cyan, weight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Text(title, style: style(20, weight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Text(subtitle, style: style(13, color: muted)),
                  if (_planBusy || (!changed && _planChecks?.result != null))
                    Row(children: [
                      if (_planBusy) ...[
                        const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                          child: CheckStatusText(
                        _planBusy
                            ? 'Checking the working tree…'
                            : 'Working tree · ${_planChecks!.result!.summary}',
                        style: style(13, color: cyan),
                      )),
                      if (_planBusy)
                        TextButton(
                            onPressed: _planChecks!.stop,
                            child: const Text('Stop checks')),
                      if (!changed)
                        TextButton(
                            onPressed: _runningChecks || _committing
                                ? null
                                : _reviewPlan,
                            child: const Text('Check details')),
                    ]),
                  if (!analyzing)
                    desk.ToggleRow(
                      toggle: true,
                      title: Text('Live local grouping', style: style(13)),
                      subtitle: Text(
                        _live &&
                                needsRefresh &&
                                (_inspectingSlice != null ||
                                    _selectedSliceId != null ||
                                    _messageOverrides.isNotEmpty)
                            ? 'Paused for review. Regroup locally to replace this proposal.'
                            : _live &&
                                    (_inspectingSlice != null ||
                                        _selectedSliceId != null ||
                                        _messageOverrides.isNotEmpty)
                                ? 'Paused for review. Your selection and edits are protected.'
                                : 'Groups files by folder and matching tests after 2 seconds idle. No AI requests or automatic commits.',
                        style: style(12, color: muted),
                      ),
                      value: _live,
                      onChanged: _live
                          ? (_) => setState(_stopLive)
                          : !canAnalyze ||
                                  _selectedSliceId != null ||
                                  _inspectingSlice != null ||
                                  _messageOverrides.isNotEmpty
                              ? null
                              : (_) => _startLive(),
                    ),
                  const SizedBox(height: 12),
                  Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 14),
                      decoration: BoxDecoration(
                          color: desk.panel,
                          border: Border.all(color: desk.rule),
                          borderRadius: BorderRadius.circular(14)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (analyzing) ...[
                              row('Current diff', summary),
                              row('Step 1', 'Read changed files'),
                              row('Step 2', 'Group changes by intent'),
                              row('Step 3', 'Check commit boundaries'),
                              const SizedBox(height: 14),
                              Text('Analysis in progress…', style: style(13)),
                              const SizedBox(height: 14),
                              Align(
                                  alignment: Alignment.centerLeft,
                                  child: action(
                                      'Keep working', widget.onKeepWorking,
                                      primary: true))
                            ] else if (showProposal && inspecting) ...[
                              row('Suggested commit',
                                  inspectedCommit!.conventionalTitle),
                              row('Included changes',
                                  '${_fileCount(inspectedHunks.map((h) => h.filePath).toSet().length)} · +${inspectedHunks.fold<int>(0, (n, h) => n + h.additionsCount)} −${inspectedHunks.fold<int>(0, (n, h) => n + h.deletionsCount)}'),
                              row(
                                  'Why this is grouped',
                                  inspectedCommit.description
                                          ?.replaceAll('\n', ' ') ??
                                      'Related changes are grouped into one reviewable slice.'),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xff282828),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: desk.rule),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.info_outline,
                                        size: 15, color: cyan),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: CheckStatusText(
                                        _runningChecks
                                            ? 'Selected-slice checks are running. You can stop them at any time.'
                                            : inspectedCheck?.summary ??
                                                (inspectedHunks.any((hunk) =>
                                                        hunk.filePath.endsWith(
                                                            '_test.go') ||
                                                        hunk.filePath.endsWith(
                                                            '_test.dart'))
                                                    ? 'No selected-slice checks have run yet. No pass/fail result is implied.'
                                                    : 'No test run is linked to this slice. No pass/fail result is implied.'),
                                        style: style(12, color: muted),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (inspectedCheck?.checkedFiles.isNotEmpty ??
                                  false) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Test files: ${inspectedCheck!.checkedFiles.join(', ')}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: style(11, color: muted),
                                ),
                              ],
                              if (inspectedCheck?.status ==
                                      SliceCheckStatus.failed ||
                                  inspectedCheck?.status ==
                                      SliceCheckStatus.timedOut) ...[
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, runSpacing: 8, children: [
                                  action(
                                      'Inspect changes', widget.onKeepWorking),
                                  action(
                                      'Retry checks',
                                      () => _runChecks(
                                          inspected!.id, inspectedHunks),
                                      primary: true),
                                ]),
                              ],
                              if (inspectedCheck?.passed == true) ...[
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, runSpacing: 8, children: [
                                  action(
                                      'Review slice',
                                      () => setState(() {
                                            _inspectingSlice =
                                                _proposal.indexWhere(
                                              (slice) =>
                                                  slice.id == inspected!.id,
                                            );
                                          })),
                                  if (widget.onBackToStack != null)
                                    action(
                                        'Back to stack', widget.onBackToStack!),
                                ]),
                              ],
                              const SizedBox(height: 8),
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                if (_planBusy)
                                  const Text('Working tree checks in progress')
                                else if (_runningChecks)
                                  action('Stop checks', _stopChecks)
                                else if (inspectedCheck?.status !=
                                        SliceCheckStatus.failed &&
                                    inspectedCheck?.status !=
                                        SliceCheckStatus.timedOut &&
                                    inspectedHunks.any((hunk) =>
                                        hunk.filePath.endsWith('_test.go') ||
                                        hunk.filePath.endsWith('_test.dart')))
                                  action(
                                    inspectedCheck == null
                                        ? 'Run checks'
                                        : 'Retry checks',
                                    () => _runChecks(
                                      inspected!.id,
                                      inspectedHunks,
                                    ),
                                    primary: true,
                                  ),
                                if (inspectedCheck != null)
                                  action('View test output', _showTestOutput),
                              ]),
                              if (_validationState != null) ...[
                                const SizedBox(height: 10),
                                CommitValidationStatePanel(
                                  state: _validationState!,
                                  changedLines: inspectedHunks.fold<int>(
                                    0,
                                    (sum, hunk) =>
                                        sum +
                                        hunk.additionsCount +
                                        hunk.deletionsCount,
                                  ),
                                  maxLoc:
                                      workspace.guardrailPolicy.maxLocPerCommit,
                                  changedFileCount: inspectedHunks
                                      .map((hunk) => hunk.filePath)
                                      .toSet()
                                      .length,
                                  maxFiles: workspace
                                      .guardrailPolicy.maxFilesPerCommit,
                                  selectedSliceNumber:
                                      '#${_inspectingSlice! + 1}',
                                  invalidPrefix: inspectedCommit.type,
                                  onViewWorkingChanges: widget.onKeepWorking,
                                  onReviewSlicingRules:
                                      widget.onReviewSlicingRules,
                                  onEditSlicingInstructions:
                                      _beginInstructionEdit,
                                  onReviewChangedFiles: widget.onKeepWorking,
                                  onEditMessage: () => setState(() {
                                    final policy = workspace.guardrailPolicy;
                                    _messageType = policy.allowedCommitTypes
                                            .contains(inspectedCommit.type)
                                        ? inspectedCommit.type
                                        : policy.allowedCommitTypes
                                                .firstOrNull ??
                                            inspectedCommit.type;
                                    _messageScope = inspectedCommit.scope ?? '';
                                    _messageSummary = inspectedCommit.summary;
                                    _editingMessageId = inspectedCommit.id;
                                    _validationState = null;
                                    _error = null;
                                  }),
                                ),
                              ] else if (_error != null) ...[
                                const SizedBox(height: 10),
                                Text(_error!,
                                    style: style(12,
                                        color: const Color(0xffffb4a9))),
                                const SizedBox(height: 6),
                                Wrap(spacing: 8, children: [
                                  if (_error!
                                          .contains('Invalid conventional') ||
                                      _error!.contains('summary'))
                                    action(
                                      'Edit message',
                                      () => setState(() {
                                        _messageType = workspace.guardrailPolicy
                                                .allowedCommitTypes
                                                .contains(inspectedCommit.type)
                                            ? inspectedCommit.type
                                            : workspace
                                                    .guardrailPolicy
                                                    .allowedCommitTypes
                                                    .firstOrNull ??
                                                inspectedCommit.type;
                                        _messageScope =
                                            inspectedCommit.scope ?? '';
                                        _messageSummary =
                                            inspectedCommit.summary;
                                        _editingMessageId = inspectedCommit.id;
                                        _error = null;
                                      }),
                                    )
                                  else if (_error!.contains('threshold') ||
                                      _error!.contains('too many files')) ...[
                                    if (_error!.contains('threshold'))
                                      action(
                                        'Edit slicing instructions',
                                        _beginInstructionEdit,
                                        primary: true,
                                      ),
                                    if (_error!.contains('too many files'))
                                      action(
                                        'Review changed files',
                                        widget.onKeepWorking,
                                      ),
                                    if (widget.onReviewSlicingRules != null)
                                      action(
                                        'Review slicing rules',
                                        widget.onReviewSlicingRules!,
                                      ),
                                  ] else
                                    action(
                                      'Refine instructions',
                                      _beginInstructionEdit,
                                    ),
                                  action(
                                    'Back to proposal',
                                    () => setState(() {
                                      _error = null;
                                      _inspectingSlice = null;
                                    }),
                                  ),
                                ]),
                              ],
                              if (_editingMessageId == inspectedCommit.id) ...[
                                const SizedBox(height: 10),
                                Text('EDIT COMMIT MESSAGE',
                                    style: style(11,
                                        color: muted, weight: FontWeight.w600)),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<String>(
                                  initialValue: workspace
                                          .guardrailPolicy.allowedCommitTypes
                                          .contains(_messageType)
                                      ? _messageType
                                      : workspace.guardrailPolicy
                                          .allowedCommitTypes.firstOrNull,
                                  decoration: const InputDecoration(
                                    labelText: 'Conventional prefix',
                                    border: OutlineInputBorder(),
                                  ),
                                  items: [
                                    for (final type in workspace
                                        .guardrailPolicy.allowedCommitTypes)
                                      DropdownMenuItem(
                                        value: type,
                                        child: Text(type),
                                      ),
                                  ],
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() => _messageType = value);
                                    }
                                  },
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  initialValue: _messageScope,
                                  decoration: const InputDecoration(
                                    labelText: 'Scope (optional)',
                                    border: OutlineInputBorder(),
                                  ),
                                  onChanged: (value) => _messageScope = value,
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  initialValue: _messageSummary,
                                  decoration: const InputDecoration(
                                    labelText: 'Commit summary',
                                    border: OutlineInputBorder(),
                                  ),
                                  onChanged: (value) => _messageSummary = value,
                                ),
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, children: [
                                  action(
                                    'Save message',
                                    () {
                                      final files = inspectedHunks
                                          .map((hunk) => hunk.filePath)
                                          .toSet()
                                          .toList();
                                      final updated = inspectedCommit.copyWith(
                                        type: _messageType,
                                        scope: _messageScope.trim(),
                                        summary: _messageSummary.trim(),
                                        changedFiles: files,
                                        additions: inspectedHunks.fold<int>(
                                          0,
                                          (sum, hunk) =>
                                              sum + hunk.additionsCount,
                                        ),
                                        deletions: inspectedHunks.fold<int>(
                                          0,
                                          (sum, hunk) =>
                                              sum + hunk.deletionsCount,
                                        ),
                                      );
                                      final errors = workspace.guardrailPolicy
                                          .validateCommit(updated);
                                      setState(() {
                                        if (errors.isEmpty) {
                                          _messageOverrides[updated.id] =
                                              updated;
                                          _editingMessageId = null;
                                          _error = null;
                                        } else {
                                          _error = errors.join('; ');
                                        }
                                      });
                                    },
                                    primary: true,
                                  ),
                                  action(
                                    'Cancel edit',
                                    () => setState(() {
                                      _editingMessageId = null;
                                      _error = null;
                                    }),
                                  ),
                                ]),
                              ],
                              const Divider(
                                  color: Color(0xff54c7f2), height: 1),
                              Text('CHANGE PREVIEW',
                                  style: style(11,
                                      color: muted, weight: FontWeight.w600)),
                              for (final hunk in inspectedHunks) ...[
                                Text('${hunk.filePath} · ${hunk.header}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: style(12, color: cyan)),
                                for (final line in hunk.lines
                                    .where((l) =>
                                        l.type == DiffLineType.addition ||
                                        l.type == DiffLineType.deletion)
                                    .take(3))
                                  Text(
                                      '${line.type == DiffLineType.addition ? '+' : '−'} ${line.content}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: style(12,
                                          color:
                                              line.type == DiffLineType.addition
                                                  ? const Color(0xff8bd49c)
                                                  : const Color(0xffffb4a9))),
                              ],
                              const SizedBox(height: 8),
                              Wrap(spacing: 12, runSpacing: 8, children: [
                                action(
                                  'Edit message',
                                  () => setState(() {
                                    _messageType = workspace
                                            .guardrailPolicy.allowedCommitTypes
                                            .contains(inspectedCommit.type)
                                        ? inspectedCommit.type
                                        : workspace
                                                .guardrailPolicy
                                                .allowedCommitTypes
                                                .firstOrNull ??
                                            inspectedCommit.type;
                                    _messageScope = inspectedCommit.scope ?? '';
                                    _messageSummary = inspectedCommit.summary;
                                    _editingMessageId = inspectedCommit.id;
                                    _error = null;
                                  }),
                                ),
                                action(
                                    'Select this slice',
                                    () => _selectSlice(
                                          inspected!,
                                          inspectedHunks,
                                        ),
                                    primary: true),
                                action(
                                    'Back to proposal',
                                    () => setState(
                                        () => _inspectingSlice = null)),
                              ])
                            ] else if (showProposal) ...[
                              Wrap(spacing: 8, children: [
                                desk.SurfaceAction(
                                  onPressed: _runningChecks || _committing
                                      ? null
                                      : _reviewPlan,
                                  icon: const Icon(Icons.fact_check_outlined),
                                  primary: true,
                                  child: const Text('Review and draft PRs'),
                                ),
                                if (_proposal.length > 1)
                                  desk.SurfaceAction(
                                    onPressed: _planBusy ||
                                            _runningChecks ||
                                            _committing
                                        ? null
                                        : _orderPlan,
                                    icon: const Icon(Icons.reorder),
                                    child: const Text('Reorder'),
                                  ),
                              ]),
                              for (var i = 0; i < _proposal.length; i++) ...[
                                if (i == 0) const SizedBox(height: 10),
                                _PlanLine(
                                    index: i,
                                    commit:
                                        _messageOverrides[_proposal[i].id] ??
                                            _proposal[i],
                                    hunks: _proposalHunks[_proposal[i].id]!,
                                    selected:
                                        _selectedSliceId == _proposal[i].id,
                                    onOpen: () =>
                                        setState(() => _inspectingSlice = i)),
                                if (i < _proposal.length - 1)
                                  const desk.Hairline(height: 0),
                              ],
                              const SizedBox(height: 14),
                              Wrap(spacing: 12, runSpacing: 8, children: [
                                if (_selectedSliceId == null)
                                  action(
                                      'Inspect first slice',
                                      changed || _proposal.isEmpty
                                          ? null
                                          : () => setState(
                                              () => _inspectingSlice = 0),
                                      primary: true)
                                else
                                  action(
                                      _committing
                                          ? 'Creating local commit…'
                                          : 'Commit locally',
                                      _committing ||
                                              changed ||
                                              _runningChecks ||
                                              _planBusy
                                          ? null
                                          : _approveSelectedSlice,
                                      primary: true),
                                action('Review working changes',
                                    widget.onKeepWorking),
                                action(
                                    'Refine instructions',
                                    _committing || _planBusy
                                        ? null
                                        : _beginInstructionEdit),
                                if (_editingReturnState != null)
                                  action('Cancel', _cancelInstructionEdit)
                              ])
                            ] else ...[
                              row(
                                  'Repository',
                                  workspace.repositoryName.isEmpty
                                      ? 'No repository selected'
                                      : workspace.repositoryName),
                              row('Base branch',
                                  widget.baseBranch ?? 'Not selected'),
                              row('Working tree', summary),
                              if (needsRefresh)
                                row(
                                    'Current branch',
                                    workspace.verifiedBranch.isEmpty
                                        ? 'Unknown'
                                        : workspace.verifiedBranch),
                              const SizedBox(height: 14),
                              Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 12),
                                  decoration: BoxDecoration(
                                      color: const Color(0xff282828),
                                      border: Border.all(color: desk.rule),
                                      borderRadius: BorderRadius.circular(8)),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text('COMMIT INSTRUCTIONS',
                                            style: style(11,
                                                color: muted,
                                                weight: FontWeight.w600)),
                                        TextField(
                                            controller: _instructions,
                                            minLines: 2,
                                            maxLines: 4,
                                            style: style(13),
                                            decoration: const InputDecoration
                                                .collapsed(
                                                hintText:
                                                    'Describe how to group your changes'))
                                      ])),
                              if ((_attempted && _error != null) ||
                                  changed) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                    liveRegion: true,
                                    child: Text(
                                        changed
                                            ? workspace.uncommittedDiffs.isEmpty
                                                ? 'The working tree changed. There are no changes left to group.'
                                                : 'The working tree changed. Refresh the grouping to run checks on the latest files.'
                                            : _error!,
                                        style: style(13,
                                            color: changed
                                                ? const Color(0xffffd580)
                                                : const Color(0xffffb4a9))))
                              ],
                              const SizedBox(height: 14),
                              Wrap(spacing: 12, runSpacing: 8, children: [
                                if (needsRefresh && _live)
                                  action('Regroup locally',
                                      canAnalyze ? _resumeLocal : null,
                                      primary: true),
                                action('Refine with AI',
                                    canAnalyze ? () => _refine() : null,
                                    primary: !_live),
                                action(
                                    'Use default grouping',
                                    canAnalyze
                                        ? () => _refine(defaults: true)
                                        : null),
                                if (needsRefresh)
                                  action('Review changed files',
                                      widget.onKeepWorking),
                                if (!changed && _editingReturnState != null)
                                  action('Cancel', _cancelInstructionEdit)
                              ])
                            ]
                          ]))
                ])));
  }
}

String workingSnapshotSignature(WorkspaceState w) => jsonEncode([
      w.repositoryPath,
      w.verifiedBranch,
      for (final f in w.uncommittedDiffs)
        [
          f.filePath,
          f.oldPath,
          f.isNew,
          f.isDeleted,
          f.isRenamed,
          for (final h in f.hunks)
            [
              h.oldStart,
              h.oldLines,
              h.newStart,
              h.newLines,
              h.header,
              for (final l in h.lines)
                [l.type.name, l.content, l.oldLineNumber, l.newLineNumber]
            ]
        ],
    ]);

class _PlanLine extends StatelessWidget {
  const _PlanLine(
      {required this.index,
      required this.commit,
      required this.hunks,
      required this.selected,
      required this.onOpen});
  final int index;
  final AtomicCommitUnit commit;
  final List<DiffHunk> hunks;
  final bool selected;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final files = hunks.map((h) => h.filePath).toSet();
    final plus = hunks.fold<int>(0, (v, h) => v + h.additionsCount);
    final minus = hunks.fold<int>(0, (v, h) => v + h.deletionsCount);
    return desk.SurfaceAction(
        bare: true,
        selected: selected,
        onPressed: onOpen,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(children: [
          Text((index + 1).toString().padLeft(2, '0'),
              style: desk.face(11, color: desk.quiet)),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(commit.conventionalTitle,
                    style: desk.face(13, weight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(
                    '${_WindowsPlanJourneyState._fileCount(files.length)} · ${files.join(' · ')}',
                    overflow: TextOverflow.ellipsis,
                    style: desk.face(11.5, color: desk.quiet)),
                if (commit.description != null)
                  Text(commit.description!,
                      style: desk.face(11.5, color: desk.ember)),
              ])),
          const SizedBox(width: 8),
          if (selected)
            Text('SELECTED', style: desk.face(10, color: desk.accent)),
          const SizedBox(width: 8),
          Text('+$plus', style: desk.face(12, color: desk.leaf)),
          const SizedBox(width: 8),
          Text('−$minus', style: desk.face(12, color: const Color(0xffef9794))),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, size: 15, color: desk.quiet)
        ]));
  }
}
