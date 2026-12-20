import 'review_question.dart';
import 'local_commit_review.dart';
import 'desktop_controls.dart' as desk;
import 'dart:async';
import 'dart:convert';
import '../../../domain/usecases/group_local_changes.dart';
import '../../../domain/usecases/workspace_review_request.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'check_status_text.dart';
import 'plan_review.dart';
import 'plan_checks.dart';
import 'proposal_order.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/local_prompt_session_history.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../core/platform/related_tests.dart';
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
      this.reviewRevision = 0,
      this.watchRevision = 0,
      this.promptSessionId,
      this.selectedScopeSnapshot,
      this.onSelectedScopeChanged,
      this.onLifecycleEvent,
      this.onPlanStatus,
      this.checkRunner = const SliceCheckRunner(),
      this.restoreBackgroundChecks,
      this.retainBackgroundChecks,
      this.discardBackgroundChecks,
      this.onBackToStack,
      required this.onKeepWorking,
      this.onReviewSlicingRules,
      this.onOpenPublishReview,
      required this.onApproveCommit});
  final String repositoryPath;
  final String initialInstructions;
  final String? baseBranch;
  final String currentBranch;
  final bool reopenedPrompt;
  final int reviewRevision;
  final int watchRevision;
  final String? promptSessionId;
  final LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot;
  final ValueChanged<LocalPromptSelectedScopeSnapshot?>? onSelectedScopeChanged;
  final ValueChanged<AgentChatLifecycleEvent>? onLifecycleEvent;
  final SliceCheckRunner checkRunner;
  final PlanChecks? Function(String repository, String snapshot)?
      restoreBackgroundChecks;
  final void Function(String repository, String snapshot, PlanChecks checks)?
      retainBackgroundChecks;
  final void Function(String repository, String snapshot, PlanChecks checks)?
      discardBackgroundChecks;
  final ValueChanged<String?>? onPlanStatus;
  final VoidCallback? onBackToStack;
  final VoidCallback onKeepWorking;
  final Future<void> Function()? onReviewSlicingRules;
  final VoidCallback? onOpenPublishReview;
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
  String? _liveStopNotice;
  bool _allSlices = false;
  Future<void> _findSlice() async {
    final proposal = _proposal;
    final version = _requestVersion;
    final entries = [
      for (final slice in proposal)
        (
          title: (_messageOverrides[slice.id] ?? slice).conventionalTitle,
          paths:
              _proposalHunks[slice.id]!.map((h) => h.filePath).toSet().toList(),
        )
    ];
    final index = await showDialog<int>(
      context: context,
      builder: (_) => _SliceSearch(entries),
    );
    if (!mounted || index == null || version != _requestVersion) return;
    if (proposal != _proposal ||
        _snapshot != workingSnapshotSignature(ref.read(workspaceProvider))) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Files changed during search. Search the updated plan again.')));
      return;
    }
    _inspectSlice(index);
  }

  void _inspectSlice(int index) {
    if (index < 0 || index >= _proposal.length) return;
    setState(() {
      _inspectingSlice = index;
      _error = null;
      _validationState = null;
    });
  }

  String? _expandedFiles;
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
      _finishReview();
    }
  }

  void _finishReview() {
    _reviewOpen = false;
    if (!mounted || !_live) return;
    final current = ref.read(workspaceProvider);
    if (_snapshot != workingSnapshotSignature(current)) _queueRegroup();
  }

  PlanChecks? _planChecks;
  bool _planChecksRetained = false;
  VoidCallback? _planChecksListener;
  String? _planChecksSnapshot;
  bool get _planBusy => _planChecks?.running == true;

  void _publishStatus(String? message) {
    final notify = widget.onPlanStatus;
    // Workspace refreshes and disposal can occur during the shell build.
    if (notify != null) scheduleMicrotask(() => notify(message));
  }

  Set<String>? _liveSelection;

  void _clearPlanChecks(
      {bool keepSelection = false, bool preserveInBackground = false}) {
    if (!keepSelection) {
      _liveSelection = null;
    } else if (_planChecks?.selection != null) {
      _liveSelection = _planChecks!.selection!.toSet();
    }
    final checks = _planChecks;
    if (checks != null) {
      _publishStatus(null);
      final keep = _planChecksRetained && preserveInBackground;
      if (_planChecksListener != null) {
        checks.removeListener(_planChecksListener!);
      }
      if (!keep) {
        if (_planChecksRetained && _planChecksSnapshot != null) {
          widget.discardBackgroundChecks
              ?.call(widget.repositoryPath, _planChecksSnapshot!, checks);
        }
        checks.dispose();
      }
    }
    _planChecks = null;
    _planChecksRetained = false;
    _planChecksListener = null;
    _planChecksSnapshot = null;
  }

  // Keep retry suggestions across live saves, but never apply an old
  // failure to a new working tree or forget it when a checkbox changes.
  final _retryTargets = <String>{};
  final _unfinishedTargets = <String>{};
  final _failedTargets = <String, SliceCheckResult>{};
  String? _failureSnapshot;

  void _rememberTargets(SliceCheckResult result) {
    if (_failureSnapshot != _snapshot) {
      _failedTargets.clear();
      _failureSnapshot = _snapshot;
    }
    for (final file in result.checkedFiles) {
      final path = file.replaceAll('\\', '/');
      final status = result.fileStatuses[path] ??
          result.fileStatuses[file] ??
          (result.passed || result.checkedFiles.length == 1
              ? result.status
              : null);
      if (status == SliceCheckStatus.passed) {
        final package = goPackage(path);
        if (package != null) {
          _failedTargets.removeWhere((key, _) => goPackage(key) == package);
          _retryTargets.removeWhere((key) => goPackage(key) == package);
        }
        _unfinishedTargets.remove(path);
        _retryTargets.remove(path);
        _failedTargets.remove(path);
      } else if (status == SliceCheckStatus.failed ||
          status == SliceCheckStatus.timedOut) {
        _retryTargets.add(path);
        _failedTargets[path] = result;
      }
    }
  }

  Set<String> _slicePaths(AtomicCommitUnit? slice, List<DiffHunk> hunks) =>
      (slice?.changedFiles.isNotEmpty == true
              ? slice!.changedFiles
              : hunks.map((hunk) => hunk.filePath))
          .map((path) => path.replaceAll('\\', '/'))
          .toSet();

  SliceCheckResult? _sliceResult(String id) {
    final slice = _proposal.where((proposal) => proposal.id == id).firstOrNull;
    final hunks = _proposalHunks[id] ?? const <DiffHunk>[];
    if (_failureSnapshot == _snapshot && _failedTargets.isNotEmpty) {
      for (final path
          in matchingTargets(_slicePaths(slice, hunks), _failedTargets.keys)) {
        final failure = _failedTargets[path];
        if (failure != null) return failure;
      }
    }
    final previous = _sliceChecks[id];
    final checks = _planChecks?.result;
    if (checks == null) return previous;
    final required = _slicePaths(slice, hunks).where(isSupportedTest).toSet();
    if (required.isEmpty && previous != null && !previous.passed) {
      required.addAll(
          previous.checkedFiles.map((file) => file.replaceAll('\\', '/')));
    }
    if (required.isEmpty) return previous;
    final covered =
        checks.checkedFiles.map((f) => f.replaceAll('\\', '/')).toSet();
    if (!covered.containsAll(required)) return previous;
    if (!checks.passed &&
        required.every(
            (file) => checks.fileStatuses[file] == SliceCheckStatus.passed)) {
      return SliceCheckResult(
        status: SliceCheckStatus.passed,
        summary:
            'All required targets passed. Other plan checks did not finish successfully.',
        command: '',
        output: '',
        checkedFiles: required.toList(),
      );
    }
    return checks;
  }

  Future<void> _reviewPlan({DraftView? previousView}) async {
    if (_reviewOpen || _runningChecks || _committing) return;
    final snapshot = _snapshot;
    if (snapshot == null) return;
    final session = widget.promptSessionId;
    final version = _requestVersion;
    final workspace = ref.read(workspaceProvider);
    final commits = [for (final c in _proposal) _messageOverrides[c.id] ?? c];
    final proposedPaths = commits
        .expand((commit) => [
              ...commit.changedFiles,
              ...(_proposalHunks[commit.id] ?? const <DiffHunk>[])
                  .map((hunk) => hunk.filePath),
            ])
        .map((path) => path.replaceAll('\\', '/'))
        .toSet();
    final membership = _proposalHunks;
    final container = ProviderScope.containerOf(context, listen: false);
    Future<bool> verify() async {
      await container.read(workspaceProvider.notifier).refreshWorkspace();
      final fresh = container.read(workspaceProvider);
      return !fresh.isLoading &&
          fresh.errorMessage == null &&
          workingSnapshotSignature(fresh) == snapshot;
    }

    if (_planChecks?.stale == true && !_planBusy) {
      _clearPlanChecks(keepSelection: _live);
    }
    final restored = _planChecks == null
        ? widget.restoreBackgroundChecks?.call(widget.repositoryPath, snapshot)
        : null;
    final checks = _planChecks ??= restored ??
        PlanChecks(
          repository: widget.repositoryPath,
          runner: widget.checkRunner,
          verify: verify,
        )
      ..selection = _liveSelection?.toSet();
    _planChecksRetained = restored != null;
    _planChecksSnapshot = snapshot;
    if (_planChecksListener == null) {
      _planChecksListener = () {
        if (!mounted || !identical(_planChecks, checks)) return;
        if ((checks.running || checks.result != null) &&
            widget.retainBackgroundChecks != null) {
          widget.retainBackgroundChecks!(
              widget.repositoryPath, snapshot, checks);
          _planChecksRetained = true;
          _planChecksSnapshot = snapshot;
        }
        if (checks.result case final completed?) {
          _unfinishedTargets.addAll((checks.selection ?? const <String>{})
              .map((file) => file.replaceAll('\\', '/')));
          _rememberTargets(completed);
        }
        _publishStatus(checks.stale
            ? 'Working tree changed. Review the plan again.'
            : checks.running
                ? checks.progress ?? 'Checking the working tree…'
                : checks.result?.summary);
        setState(() {
          if (_planBusy) {
            _sliceChecks.removeWhere((_, result) => result.passed);
          }
        });
      };
      checks.addListener(_planChecksListener!);
    }
    _reviewOpen = true;
    _regroup?.cancel();
    DraftView? refreshRequested;
    try {
      final composer = ReviewComposer.of(context);
      final question = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => PlanReview(
          retryTargets: _retryTargets,
          unfinishedTargets: _unfinishedTargets,
          previousView: previousView,
          refreshLive: _live &&
                  _selectedSliceId == null &&
                  _inspectingSlice == null &&
                  _messageOverrides.isEmpty &&
                  _editingMessageId == null
              ? (view) {
                  refreshRequested = view;
                  Navigator.pop(dialog);
                }
              : null,
          canAsk: composer != null,
          onReviewSlicingRules: widget.onReviewSlicingRules == null
              ? null
              : () async {
                  final before = ref.read(workspaceProvider).guardrailPolicy;
                  Navigator.of(dialog).pop();
                  await widget.onReviewSlicingRules!.call();
                  if (!mounted) return;
                  final after = ref.read(workspaceProvider).guardrailPolicy;
                  if (jsonEncode(before.toJson()) !=
                      jsonEncode(after.toJson())) {
                    await _refine(local: true);
                  }
                },
          onOpenPublishReview: widget.onOpenPublishReview,
          repository: widget.repositoryPath,
          checks: checks,
          commits: commits,
          membership: membership,
          policy: workspace.guardrailPolicy,
          omittedFiles: [
            for (final file in workspace.uncommittedDiffs)
              if (file.hunks.isEmpty &&
                  !proposedPaths.contains(file.filePath.replaceAll('\\', '/')))
                file.filePath,
          ],
          verify: verify,
        ),
      );
      if (question != null &&
          mounted &&
          version == _requestVersion &&
          widget.promptSessionId == session) {
        ReviewComposer.of(context)?.prepare(question);
      }
    } finally {
      _finishReview();
    }
    if (refreshRequested != null &&
        mounted &&
        _live &&
        widget.promptSessionId == session &&
        version == _requestVersion &&
        ref.read(workspaceProvider).uncommittedDiffs.isNotEmpty) {
      await _openRequestedReview(version, previousView: refreshRequested);
    }
  }

  Timer? _regroup;
  Timer? _liveRefresh;

  void _startLive({bool keepPlan = false}) {
    setState(() {
      _live = true;
      _liveStopNotice = null;
      _error = null;
    });
    if (!keepPlan && ref.read(workspaceProvider).uncommittedDiffs.isNotEmpty) {
      _refine(local: true);
    }
    // Some local daemon versions only emit events for Otto's own Git actions.
    // Reconcile IDE saves without starting another request during a refresh.
    _liveRefresh?.cancel();
    _liveRefresh = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted ||
          !_live ||
          (_reviewOpen && _planChecks == null) ||
          _running ||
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
    _liveSelection = null;
    _liveRefresh?.cancel();
    _regroup?.cancel();
    _live = false;
  }

  bool _changedDuringRun = false;

  void _scheduleLocal(WorkspaceState? previous, WorkspaceState next) {
    if ((_runningChecks || _sliceChecks.isNotEmpty) &&
        _snapshot != workingSnapshotSignature(next)) {
      _sliceChecks.clear();
      if (_runningChecks) {
        _changedDuringRun = true;
        _checkCancellation?.cancel();
      }
    }
    if (_planChecks != null && _snapshot != workingSnapshotSignature(next)) {
      _planChecks!.invalidate();
    }
    if (!_live || previous == null) return;
    if (previous.repositoryPath != next.repositoryPath ||
        previous.verifiedBranch != next.verifiedBranch ||
        previous.currentBranch != next.currentBranch) {
      setState(() {
        _stopLive();
        _liveStopNotice =
            'Branch changed · live grouping stopped. Start it again on this branch.';
      });
      return;
    }
    if (workingSnapshotSignature(previous) == workingSnapshotSignature(next)) {
      return;
    }
    _queueRegroup();
  }

  bool get _canAutoGroup =>
      _live &&
      !_reviewOpen &&
      !_running &&
      !_runningChecks &&
      !_committing &&
      _inspectingSlice == null &&
      _selectedSliceId == null &&
      _editingMessageId == null &&
      _messageOverrides.isEmpty;

  void _queueRegroup() {
    _regroup?.cancel();
    _regroup = Timer(const Duration(seconds: 2), () {
      if (!mounted || !_canAutoGroup) return;
      final current = ref.read(workspaceProvider);
      if (current.errorMessage != null) return;
      if (current.isLoading || _planBusy) {
        _queueRegroup();
        return;
      }
      if (current.uncommittedDiffs.isEmpty) {
        _clearPlanChecks();
        setState(() {
          _snapshot = null;
          _proposal = const [];
          _proposalHunks = const {};
          _sliceChecks.clear();
          _error = null;
          _editing = true;
        });
        return;
      }
      if (_snapshot == workingSnapshotSignature(current)) {
        return;
      }
      _refine(local: true, savedEdits: true);
    });
  }

  final _sliceChecks = <String, SliceCheckResult>{};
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
  String? _groupingNotice;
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
      WorkspaceReviewRequest.watch(widget.initialInstructions) ||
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
      await _openRequestedReview(version,
          watch: WorkspaceReviewRequest.watch(widget.initialInstructions));
    });
  }

  // Reopening a review is a new command even when the prompt is identical.
  // Keep edits, order, and running checks attached to the current proposal.
  Future<void> _openRequestedReview(int version,
      {bool watch = false, DraftView? previousView}) async {
    if (watch && _live) return;
    if (!mounted || version != _requestVersion || _reviewOpen || _committing) {
      return;
    }
    if (watch &&
        (_planBusy ||
            _inspectingSlice != null ||
            _messageOverrides.isNotEmpty ||
            _editingMessageId != null)) {
      setState(() => _error =
          'Finish the current review or checks before starting live grouping.');
      return;
    }
    if (_planBusy) {
      await _reviewPlan(previousView: previousView);
      return;
    }
    if (_running || _runningChecks) {
      setState(() => _error =
          'Wait for the current operation to finish before reviewing.');
      return;
    }
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted || version != _requestVersion) return;
    final fresh = ref.read(workspaceProvider);
    if (fresh.isLoading ||
        fresh.errorMessage != null ||
        _canonicalRepositoryPath(fresh.repositoryPath) !=
            _canonicalRepositoryPath(widget.repositoryPath)) {
      setState(() {
        _attempted = true;
        _error =
            'Could not verify the current repository. Refresh Working changes and try again.';
      });
      return;
    }
    if (watch) {
      if (_running ||
          _runningChecks ||
          _planBusy ||
          _committing ||
          _reviewOpen ||
          _inspectingSlice != null ||
          _messageOverrides.isNotEmpty ||
          _editingMessageId != null ||
          _live) {
        return;
      }
      final current =
          _proposal.isNotEmpty && _snapshot == workingSnapshotSignature(fresh);
      if (_selectedSliceId != null && !current) {
        setState(
            () => _error = 'Review your changes before replacing this plan.');
        return;
      }
      _startLive(keepPlan: current);
      return;
    }
    if (_proposal.isEmpty || _snapshot != workingSnapshotSignature(fresh)) {
      if (_messageOverrides.isNotEmpty ||
          _editingMessageId != null ||
          _selectedSliceId != null) {
        setState(
            () => _error = 'Review your changes before replacing this plan.');
        return;
      }
      await _refine(local: true);
    }
    if (mounted &&
        version == _requestVersion &&
        _proposal.isNotEmpty &&
        _snapshot == workingSnapshotSignature(ref.read(workspaceProvider))) {
      await _reviewPlan(previousView: previousView);
    }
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
      _allSlices = false;
      _expandedFiles = null;
      _instructions.text = widget.initialInstructions;
      _error = null;
      _validationState = null;
      _proposal = const [];
      _proposalHunks = const {};
      _selectedSliceId = null;
      _inspectingSlice = null;
      _snapshot = null;
      _clearPlanChecks(preserveInBackground: sessionChanged);
      _retryTargets.clear();
      _unfinishedTargets.clear();
      _failedTargets.clear();
      _failureSnapshot = null;
      _sliceChecks.clear();
      _runningChecks = false;
      _checkCancellation?.cancel();
      _checkCancellation = null;
      _messageOverrides.clear();
      _editingMessageId = null;
      _editingReturnState = null;
      _scheduleRequest();
    } else if (widget.watchRevision != oldWidget.watchRevision) {
      final version = _requestVersion;
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _openRequestedReview(version, watch: true));
    } else if (widget.reviewRevision != oldWidget.reviewRevision &&
        _requestedReview) {
      final version = _requestVersion;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _openRequestedReview(version));
    }
  }

  @override
  void dispose() {
    _clearPlanChecks(preserveInBackground: true);
    _stopLive();
    _checkCancellation?.cancel();
    _instructions.dispose();
    super.dispose();
  }

  // An unavailable retry provides no evidence that a previous failure cleared.
  void _recordCheck(String id, SliceCheckResult result) {
    final prior = _sliceChecks[id];
    if (result.status == SliceCheckStatus.unavailable &&
        prior != null &&
        !prior.passed &&
        prior.status != SliceCheckStatus.unavailable) {
      _error =
          'Retry unavailable. The previous check still needs to pass. ${result.summary}';
      return;
    }
    _sliceChecks[id] = result;
  }

  Future<void> _runChecks(String sliceId, List<DiffHunk> hunks,
      {List<String>? changedFiles}) async {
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
        _planBusy) {
      return;
    }
    final currentWorkspace = ref.read(workspaceProvider);
    if (currentWorkspace.isLoading ||
        currentWorkspace.errorMessage != null ||
        _snapshot == null ||
        _snapshot != workingSnapshotSignature(currentWorkspace)) {
      setState(() {
        _recordCheck(
            sliceId,
            const SliceCheckResult(
              status: SliceCheckStatus.unavailable,
              summary:
                  'The working snapshot changed. Review the selected slice and analyze it again before running checks.',
              command: '',
              output: '',
              checkedFiles: [],
            ));
      });
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working snapshot changed. Review the selected slice and analyze it again before running checks.',
      );
      return;
    }
    final files = (changedFiles?.isNotEmpty == true
            ? changedFiles!
            : hunks.map((hunk) => hunk.filePath).toSet().toList())
        .toSet()
        .toList()
      ..sort();
    final cancellation = SliceCheckCancellation();
    // An explicit retry supersedes any earlier passing plan run.
    _clearPlanChecks();
    setState(() {
      _runningChecks = true;
      _changedDuringRun = false;
      if (_sliceChecks[sliceId]?.passed == true) _sliceChecks.remove(sliceId);
      _error = null;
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
      if (!mounted || !identical(_checkCancellation, cancellation)) return;
      if (result.status != SliceCheckStatus.stopped && !_changedDuringRun) {
        await ref.read(workspaceProvider.notifier).refreshWorkspace();
      }
      if (!mounted || !identical(_checkCancellation, cancellation)) return;
      final after = ref.read(workspaceProvider);
      if (_changedDuringRun ||
          after.isLoading ||
          after.errorMessage != null ||
          _snapshot != workingSnapshotSignature(after)) {
        setState(() {
          _runningChecks = false;
          _checkCancellation = null;
          _error =
              'Could not verify the same working tree after checks. Review changes and rerun.';
        });
        _emitLifecycle(AgentChatLifecycleKind.snapshotChanged, _error!);
        return;
      }
    } catch (error) {
      if (!mounted || !identical(_checkCancellation, cancellation)) return;
      setState(() {
        _runningChecks = false;
        _checkCancellation = null;
        _recordCheck(
            sliceId,
            SliceCheckResult(
              status: SliceCheckStatus.unavailable,
              summary: 'Selected-slice checks could not be completed: $error',
              command: '',
              output: '$error',
              checkedFiles: const [],
            ));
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
      _recordCheck(sliceId, result);
      _rememberTargets(result);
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
      hunks.map(_hunkFingerprint).map(scopeFingerprint).toList()..sort();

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
        scopeFingerprint(workingSnapshotSignature(workspace));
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
        ? null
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
    bool savedEdits = false,
    LocalPromptSelectedScopeSnapshot? restoreScope,
  }) async {
    if (_running || _planBusy) return;
    _clearPlanChecks(keepSelection: _live && local);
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
      _groupingNotice = null;
      _proposal = const [];
      _proposalHunks = const {};
      _inspectingSlice = null;
      _selectedSliceId = null;
      _messageOverrides.clear();
      _editingMessageId = null;
      _editingReturnState = null;
      _sliceChecks.clear();
      _snapshot = before;
    });
    if (!local) {
      _emitLifecycle(
        AgentChatLifecycleKind.analysisStarted,
        defaults
            ? 'Analyzing the current diff with your selected AI provider and Otto’s default grouping instructions.'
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
          if (!local) {
            final fallback = groupLocalChanges(
              workspace.uncommittedDiffs,
              _currentBranch(workspace),
              workspace.guardrailPolicy,
            );
            try {
              final fallbackHunks =
                  resolveProposalHunks(fallback, workspace.uncommittedDiffs);
              _proposal = fallback;
              _proposalHunks = fallbackHunks;
              _groupingNotice =
                  'The AI proposal omitted some changes. Otto prepared a complete local grouping; review every slice before continuing.';
              _error = null;
            } on FormatException catch (fallbackError) {
              _error = 'Cannot verify the proposed grouping: ${e.message} '
                  'Local fallback also failed: ${fallbackError.message}';
            }
          } else {
            _error = 'Cannot verify the proposed grouping: ${e.message}';
          }
        }
      }
    });
    if (local && _live) {
      final count = _proposal.length;
      _publishStatus(_error == null
          ? 'Grouping updated · $count ${count == 1 ? 'slice' : 'slices'} ready to review.'
          : 'Grouping needs review · $_error');
      if (savedEdits && _error == null && results.isNotEmpty) {
        final titles = _proposal
            .take(3)
            .map((slice) => slice.conventionalTitle)
            .join(', ');
        final remaining =
            _proposal.length > 3 ? ' and ${_proposal.length - 3} more' : '';
        final changedFiles =
            ref.read(workspaceProvider).uncommittedDiffs.length;
        _emitLifecycle(
          AgentChatLifecycleKind.analysisCompleted,
          'Live grouping refreshed from the latest working tree ($changedFiles ${changedFiles == 1 ? 'changed file' : 'changed files'}): $titles$remaining. Review the proposed slices before committing.',
        );
      } else if (savedEdits && _error != null) {
        _emitLifecycle(
          AgentChatLifecycleKind.analysisFailed,
          'Live grouping needs review: $_error',
        );
      }
    }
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
        'Analysis proposed ${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'}${selected.isEmpty ? '' : ': $selected$remaining.'}${_groupingNotice == null ? '' : ' The AI grouping missed changes, so Otto prepared a complete local grouping for review.'}',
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
        workingSnapshotFingerprint:
            scopeFingerprint(workingSnapshotSignature(workspace)),
        sliceId: sliceId,
        hunkFingerprints: _scopeHunkFingerprints(hunks),
      );

  final _selectedActions = GlobalKey();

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
      _validationState = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _selectedActions.currentContext;
      if (mounted && target != null && slice.id == _selectedSliceId) {
        Scrollable.ensureVisible(target, alignment: 0.5);
      }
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
    final files = {
      ...commit.changedFiles,
      ...hunks.map((hunk) => hunk.filePath),
    }.toList()
      ..sort();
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
    final testFiles = files.where(isSupportedTest).toList(growable: false);
    final check = _sliceResult(commit.id);
    final unsuccessful = check != null &&
        !check.passed &&
        check.status != SliceCheckStatus.unavailable;
    if ((testFiles.isNotEmpty && check?.passed != true) || unsuccessful) {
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
    // Compare the underlying runs. A per-slice summary can be rebuilt
    // from a mixed plan result each time the inspector reads it.
    final reviewedPlan = _planChecks?.result;
    final reviewedSlice = _sliceChecks[commit.id];
    final approvedSnapshot = _snapshot;
    final version = _requestVersion;
    final invalidated = ValueNotifier(false);
    final watch = ref.listenManual(workspaceProvider, (_, next) {
      if (!invalidated.value &&
          (next.errorMessage != null ||
              workingSnapshotSignature(next) != approvedSnapshot ||
              next.guardrailPolicy.validateCommit(candidate).isNotEmpty)) {
        invalidated.value = true;
      }
    }, fireImmediately: true);
    final bool? confirmed;
    try {
      confirmed = await reviewLocalCommit(
        context,
        invalidated: invalidated,
        title: commit.conventionalTitle,
        branch: workspace.verifiedBranch.isNotEmpty
            ? workspace.verifiedBranch
            : workspace.currentBranch,
        base: widget.baseBranch,
        hunks: hunks,
        changedFiles: files,
        check: check,
        live: _live,
      );
      if (invalidated.value) return;
    } finally {
      watch.close();
      invalidated.dispose();
    }
    if (confirmed != true || !mounted || version != _requestVersion) return;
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
    if (version != _requestVersion ||
        _snapshot != approvedSnapshot ||
        reviewedPlan != _planChecks?.result ||
        reviewedSlice != _sliceChecks[commit.id] ||
        fresh.guardrailPolicy.validateCommit(candidate).isNotEmpty ||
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
    if (version != _requestVersion) return;
    if (!_live) {
      widget.onKeepWorking();
      return;
    }
    _regroup?.cancel();
    widget.onSelectedScopeChanged?.call(null);
    final remaining = ref.read(workspaceProvider);
    setState(() {
      _selectedSliceId = null;
      _inspectingSlice = null;
      _messageOverrides.remove(commit.id);
      _sliceChecks.clear();
      _clearPlanChecks(keepSelection: remaining.uncommittedDiffs.isNotEmpty);
      if (remaining.uncommittedDiffs.isEmpty) {
        _proposal = const [];
        _proposalHunks = const {};
        _snapshot = null;
        _editing = true;
      }
    });
    if (_messageOverrides.isEmpty &&
        remaining.uncommittedDiffs.isNotEmpty &&
        !remaining.isLoading &&
        remaining.errorMessage == null &&
        workingSnapshotSignature(remaining) != approvedSnapshot) {
      await _refine(local: true);
    }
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
    final canWatch = !_planBusy &&
        !_runningChecks &&
        !_committing &&
        workspace.repositoryPath.isNotEmpty &&
        workspace.errorMessage == null &&
        !workspace.isLoading;
    final canAnalyze = canWatch && workspace.uncommittedDiffs.isNotEmpty;
    final waiting = _live &&
        _snapshot == null &&
        workspace.uncommittedDiffs.isEmpty &&
        workspace.errorMessage == null;
    final workingAgents = workspace.activeAgents
        .where((agent) =>
            agent.isActive && agent.status.toLowerCase() == 'working')
        .toList(growable: false);
    final workingAgentNames = [
      ...workingAgents.take(2).map((agent) => agent.name),
      if (workingAgents.length > 2) '+ ${workingAgents.length - 2} more',
    ].join(', ');
    final workingAgentFiles =
        workingAgents.expand((agent) => agent.activeFiles).take(2).join(', ');
    final agentActivity = _live && workingAgents.isNotEmpty
        ? '${workingAgents.length} connected coding ${workingAgents.length == 1 ? 'agent is' : 'agents are'} working · $workingAgentNames${workingAgentFiles.isEmpty ? '' : ' · $workingAgentFiles'}'
        : null;
    final showProposal =
        !_editing && !analyzing && !changed && _proposal.isNotEmpty;
    final inspecting = showProposal && _inspectingSlice != null;
    final inspected = inspecting ? _proposal[_inspectingSlice!] : null;
    final inspectedCommit = inspected == null
        ? null
        : (_messageOverrides[inspected.id] ?? inspected);
    final inspectedHunks =
        inspecting ? _proposalHunks[inspected!.id]! : const <DiffHunk>[];
    final paths = _slicePaths(inspectedCommit, inspectedHunks);
    final preview = inspectedHunks.take(4).toList();
    final otherPaths = paths.difference(preview.map((h) => h.filePath).toSet());
    final siblingCount = paths.length == 1
        ? _proposal
            .where((slice) => _proposalHunks[slice.id]!
                .any((h) => h.filePath == paths.single))
            .length
        : 0;
    final canNavigate = !_runningChecks &&
        !_committing &&
        _editingMessageId == null &&
        _validationState == null &&
        _error == null;
    void moveBy(int offset) {
      _inspectSlice(_inspectingSlice! + offset);
    }

    final hasTests = paths.any(isSupportedTest);
    final hasSource = paths.any((path) =>
        path.endsWith('.go') ||
        path.endsWith('.dart') ||
        path.endsWith('.py') ||
        RegExp(r'\.(js|jsx|mjs|cjs|ts|tsx)$').hasMatch(path));
    final inspectedCheck =
        inspected == null ? null : _sliceResult(inspected.id);
    final adds =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.additions);
    final dels =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.deletions);
    final summary =
        '${_fileCount(workspace.uncommittedDiffs.length)} · +$adds −$dels';
    final title = waiting
        ? 'Watching for changes'
        : needsRefresh
            ? 'Update your commit plan'
            : analyzing
                ? 'Analyzing the working tree'
                : inspecting
                    ? 'Inspect slice ${_inspectingSlice! + 1} of ${_proposal.length}'
                    : showProposal
                        ? '${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'} proposed'
                        : 'Describe how the changes should be committed';
    final subtitle = waiting
        ? 'Save a file in your editor. Otto will group your changes here for review.'
        : needsRefresh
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
    final overview = showProposal && !inspecting;
    final visible = [
      for (var i = 0; i < _proposal.length; i++)
        if (_allSlices || i < 6 || _proposal[i].id == _selectedSliceId) i,
    ];
    final paused = _selectedSliceId != null || _messageOverrides.isNotEmpty;
    final liveButton = Tooltip(
        message: !_live && _selectedSliceId != null
            ? 'Watch for changes and keep this selection'
            : paused
                ? 'Grouping paused while reviewing edits'
                : 'Group saved edits locally without automatic commits',
        child: desk.SurfaceAction(
            radius: 24,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            onPressed: _live
                ? () => setState(_stopLive)
                : canWatch && _messageOverrides.isEmpty
                    ? () => _startLive(keepPlan: _selectedSliceId != null)
                    : null,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.circle, size: 7, color: _live ? desk.ink : desk.quiet),
              const SizedBox(width: 6),
              const Text('Live local grouping'),
              Text(_live ? (paused ? ' paused' : ' on') : ' off'),
            ])));
    // While saves are settling, don't offer a second analysis or actions
    // against the previous snapshot. Paused reviews still need manual refresh.
    if (_canAutoGroup &&
        _regroup?.isActive == true &&
        workspace.errorMessage == null &&
        (changed ||
            (_snapshot == null && workspace.uncommittedDiffs.isNotEmpty))) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
              liveRegion: true,
              child: Text('Updating commit groups',
                  style: desk.face(24, weight: FontWeight.w600))),
          const SizedBox(height: 6),
          Text('$summary · Regrouping locally after 2 seconds without edits.',
              style: desk.face(14, color: desk.quiet)),
          const SizedBox(height: 16),
          liveButton,
        ]),
      );
    }
    final heading =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: desk.face(24, weight: FontWeight.w600)),
      const SizedBox(height: 6),
      Text(subtitle, style: desk.face(14, color: desk.quiet)),
    ]);
    return Container(
        color: const Color(0xff141517),
        child: _PlanViewport(
            overview: overview,
            footer: overview
                ? Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                        desk.SurfaceAction(
                            primary: true,
                            fill: desk.accent,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            onPressed: _runningChecks || _committing
                                ? null
                                : _reviewPlan,
                            child: const Text('Review and draft PRs',
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600))),
                        if (_proposal.length > 1)
                          desk.SurfaceAction(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 12),
                              onPressed:
                                  _planBusy || _runningChecks || _committing
                                      ? null
                                      : _orderPlan,
                              child: const Text('Reorder',
                                  style: TextStyle(fontSize: 14))),
                        desk.ChoiceMenu(
                            entries: const [
                              (
                                id: 'inspect',
                                label: 'Inspect first slice',
                                icon: Icons.search
                              ),
                              (
                                id: 'changes',
                                label: 'Review working changes',
                                icon: Icons.folder_outlined
                              ),
                              (
                                id: 'edit',
                                label: 'Refine instructions',
                                icon: Icons.edit_outlined
                              ),
                            ],
                            onSelected: _committing || _planBusy
                                ? null
                                : (value) {
                                    if (value == 'inspect') {
                                      _inspectSlice(0);
                                    }
                                    if (value == 'changes') {
                                      widget.onKeepWorking();
                                    }
                                    if (value == 'edit') {
                                      _beginInstructionEdit();
                                    }
                                  },
                            child: const Tooltip(
                                message: 'More plan actions',
                                child: Icon(Icons.more_horiz))),
                      ])
                : null,
            selectedActions: _selectedSliceId == null ? null : _selectedActions,
            header: overview
                ? LayoutBuilder(
                    builder: (_, bounds) => bounds.maxWidth >= 640 &&
                            MediaQuery.textScalerOf(context).scale(14) <= 16
                        ? Row(children: [
                            Expanded(child: heading),
                            const SizedBox(width: 12),
                            liveButton
                          ])
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                heading,
                                const SizedBox(height: 8),
                                liveButton
                              ]))
                : heading,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showProposal && _groupingNotice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        _groupingNotice!,
                        style: style(12, color: const Color(0xffffd580)),
                      ),
                    ),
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
                            ? _planChecks?.progress ??
                                'Checking the working tree…'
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
                  if (!analyzing && !overview)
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
                                : _liveStopNotice ??
                                    'Checks for changes every 3 seconds; groups locally after 2 seconds idle. No AI requests or automatic commits.',
                        style: style(12, color: muted),
                      ),
                      value: _live,
                      onChanged: _live
                          ? (_) => setState(_stopLive)
                          : !canWatch ||
                                  _selectedSliceId != null ||
                                  _inspectingSlice != null ||
                                  _messageOverrides.isNotEmpty
                              ? null
                              : (_) => _startLive(),
                    ),
                  if (agentActivity != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, top: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.hub_outlined,
                              size: 14, color: muted),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              agentActivity,
                              style: style(12, color: muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 20),
                  Container(
                      clipBehavior: Clip.antiAlias,
                      padding: overview
                          ? EdgeInsets.zero
                          : const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 14),
                      decoration: BoxDecoration(
                          color: desk.panel,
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
                              Text(inspectedCommit!.conventionalTitle,
                                  style:
                                      desk.face(16, weight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                        '${_fileCount(paths.length)} · ${inspectedHunks.length} ${inspectedHunks.length == 1 ? "hunk" : "hunks"}',
                                        style: style(13, color: muted)),
                                    Text(
                                        '+${inspectedHunks.fold<int>(0, (n, h) => n + h.additionsCount)}',
                                        style: style(13,
                                            color: const Color(0xff8bd49c))),
                                    Text(
                                        '−${inspectedHunks.fold<int>(0, (n, h) => n + h.deletionsCount)}',
                                        style: style(13,
                                            color: const Color(0xffffb4a9))),
                                    if (_proposal.length > 1) ...[
                                      desk.SurfaceAction(
                                          bare: true,
                                          onPressed: canNavigate &&
                                                  _inspectingSlice! > 0
                                              ? () => moveBy(-1)
                                              : null,
                                          child: const Text('Previous slice')),
                                      desk.SurfaceAction(
                                          bare: true,
                                          onPressed: canNavigate &&
                                                  _inspectingSlice! <
                                                      _proposal.length - 1
                                              ? () => moveBy(1)
                                              : null,
                                          child: const Text('Next slice')),
                                    ]
                                  ]),
                              if (siblingCount > 1)
                                Text(
                                    'This file appears in $siblingCount slices. The current limit is ${workspace.guardrailPolicy.maxLocPerCommit} changed lines per commit.',
                                    style: style(12, color: muted)),
                              if (inspectedCommit.description
                                      ?.trim()
                                      .isNotEmpty ==
                                  true)
                                Text(inspectedCommit.description!,
                                    style: style(13)),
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
                                                (hasTests
                                                    ? 'No selected-slice checks have run yet. No pass/fail result is implied.'
                                                    : hasSource
                                                        ? 'Find matching Flutter, Python, Node or Jest tests, or run the Go package in this folder. Python checks use pytest.'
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
                                            inspected!.id,
                                            inspectedHunks,
                                            changedFiles:
                                                inspectedCommit.changedFiles,
                                          ),
                                      primary: true),
                                ]),
                              ],
                              if (inspectedCheck?.passed == true) ...[
                                const SizedBox(height: 8),
                                Wrap(spacing: 8, runSpacing: 8, children: [
                                  action(
                                      'Review slice',
                                      () => _inspectSlice(_proposal.indexWhere(
                                          (slice) =>
                                              slice.id == inspected!.id))),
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
                                    hasSource)
                                  action(
                                    inspectedCheck == null
                                        ? (hasTests
                                            ? 'Run checks'
                                            : 'Run related checks')
                                        : 'Retry checks',
                                    () => _runChecks(
                                      inspected!.id,
                                      inspectedHunks,
                                      changedFiles:
                                          inspectedCommit.changedFiles,
                                    ),
                                    primary: true,
                                  ),
                                if (inspectedCheck != null)
                                  action('View test output', _showTestOutput),
                                if (!_runningChecks &&
                                    ReviewComposer.of(context) != null &&
                                    (inspectedCheck?.status ==
                                            SliceCheckStatus.failed ||
                                        inspectedCheck?.status ==
                                            SliceCheckStatus.timedOut))
                                  action(
                                      'Draft question',
                                      () => ReviewComposer.of(context)?.prepare(
                                          checkQuestion(inspectedCheck!))),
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
                                      .union(paths)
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
                                      _validationState = null;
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
                                      final files = inspectedCommit.changedFiles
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
                              const desk.Hairline(height: 16),
                              Row(children: [
                                Expanded(
                                    child: Text('Change preview',
                                        style: desk.face(13,
                                            weight: FontWeight.w600))),
                                desk.SurfaceAction(
                                    bare: true,
                                    onPressed: () =>
                                        showSliceDiff(context, inspectedHunks),
                                    child: const Text('View full diff')),
                              ]),
                              for (final (index, hunk) in preview.indexed) ...[
                                if (index == 0 ||
                                    inspectedHunks[index - 1].filePath !=
                                        hunk.filePath)
                                  Text(hunk.filePath,
                                      style: style(12, color: cyan)),
                                const SizedBox(height: 5),
                                Text(
                                    'Line ${hunk.newLines == 0 ? hunk.oldStart : hunk.newStart}${hunk.header.isEmpty ? "" : " · ${hunk.header}"}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: style(12, color: muted)),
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
                              for (final path in otherPaths)
                                Text(path, style: style(12, color: cyan)),
                              if (inspectedHunks.length > preview.length)
                                desk.SurfaceAction(
                                    bare: true,
                                    onPressed: () =>
                                        showSliceDiff(context, inspectedHunks),
                                    child: Text(
                                        'View all ${inspectedHunks.length} hunks')),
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
                                    () => setState(() {
                                          _inspectingSlice = null;
                                          _error = null;
                                          _validationState = null;
                                        })),
                              ])
                            ] else if (showProposal) ...[
                              for (final i in visible) ...[
                                _PlanLine(
                                    index: i,
                                    expanded: _expandedFiles == _proposal[i].id,
                                    onExpand: () => setState(() =>
                                        _expandedFiles =
                                            _expandedFiles == _proposal[i].id
                                                ? null
                                                : _proposal[i].id),
                                    commit:
                                        _messageOverrides[_proposal[i].id] ??
                                            _proposal[i],
                                    hunks: _proposalHunks[_proposal[i].id]!,
                                    selected:
                                        _selectedSliceId == _proposal[i].id,
                                    onOpen: () => _inspectSlice(i)),
                                if (_selectedSliceId == _proposal[i].id)
                                  Padding(
                                      key: _selectedActions,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 8),
                                      child: Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          children: [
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
                                            action(
                                                'View full diff',
                                                () => showSliceDiff(
                                                    context,
                                                    _proposalHunks[
                                                        _proposal[i].id]!)),
                                            action(
                                                'Clear selection',
                                                _committing ||
                                                        _runningChecks ||
                                                        _planBusy
                                                    ? null
                                                    : () {
                                                        setState(() {
                                                          _selectedSliceId =
                                                              null;
                                                          _error = null;
                                                        });
                                                        widget
                                                            .onSelectedScopeChanged
                                                            ?.call(null);
                                                      }),
                                          ])),
                                if (i < _proposal.length - 1)
                                  const desk.Hairline(height: 0),
                              ],
                              if (_proposal.length > 6)
                                Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (_allSlices ||
                                          visible.length < _proposal.length)
                                        desk.SurfaceAction(
                                            bare: true,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 16, vertical: 12),
                                            onPressed: () => setState(
                                                () => _allSlices = !_allSlices),
                                            child: Text(
                                                _allSlices
                                                    ? 'Show fewer slices'
                                                    : '${_proposal.length - visible.length} more slices',
                                                style: desk.face(14,
                                                    color: desk.quiet))),
                                      desk.SurfaceAction(
                                        bare: true,
                                        onPressed:
                                            _committing ? null : _findSlice,
                                        icon: const Icon(Icons.search_rounded),
                                        child: const Text('Find slice'),
                                      )
                                    ]),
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
                                    'Use AI grouping defaults',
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
                          ])),
                ])));
  }
}

String workingSnapshotSignature(WorkspaceState w) => jsonEncode([
      w.repositoryPath,
      w.verifiedBranch.isEmpty ? w.currentBranch : w.verifiedBranch,
      for (final f in w.uncommittedDiffs)
        [
          f.filePath,
          f.oldPath,
          f.isNew,
          f.isDeleted,
          f.isRenamed,
          f.isBinary,
          f.oldMode,
          f.newMode,
          f.contentHash,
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

class _PlanViewport extends StatelessWidget {
  const _PlanViewport({
    required this.header,
    required this.child,
    required this.overview,
    required this.footer,
    required this.selectedActions,
  });
  final Widget header, child;
  final Widget? footer;
  final bool overview;
  final GlobalKey? selectedActions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, bounds) {
      // Keep the entire plan scrollable in compact windows and at large text sizes.
      final pin = overview &&
          bounds.hasBoundedHeight &&
          bounds.maxHeight >= 360 &&
          bounds.maxWidth >= 680 &&
          MediaQuery.textScalerOf(context).scale(24) <= 27 &&
          MediaQuery.textScalerOf(context).scale(14) <= 16;
      final scroll = NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth != 0 || selectedActions == null) return false;
          // Saving a chat turn can shrink the plan after its first layout.
          if (notification.metrics.extentAfter == 0) return false;
          final target = selectedActions!.currentContext;
          if (target != null && target.mounted) {
            Scrollable.ensureVisible(target,
                alignmentPolicy:
                    ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
          }
          return false;
        },
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, pin ? 0 : 8, 20, 6),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!pin) header,
            child,
            if (!pin && footer != null) ...[const SizedBox(height: 14), footer!]
          ]),
        ),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (pin)
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4), child: header),
        if (bounds.hasBoundedHeight) Expanded(child: scroll) else scroll,
        if (pin && footer != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 6), child: footer!),
      ]);
    });
  }
}

class _SliceSearch extends StatefulWidget {
  const _SliceSearch(this.entries);
  final List<({String title, List<String> paths})> entries;
  @override
  State<_SliceSearch> createState() => _SliceSearchState();
}

class _SliceSearchState extends State<_SliceSearch> {
  String query = '';
  int active = 0;
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = <({int index, String path})>[];
    for (final (i, entry) in widget.entries.indexed) {
      final path = entry.paths
          .where((p) => p.toLowerCase().replaceAll('\\', '/').contains(query))
          .firstOrNull;
      if (path != null || entry.title.toLowerCase().contains(query)) {
        matches.add((index: i, path: path ?? entry.paths.firstOrNull ?? ''));
      }
    }
    final scale = MediaQuery.textScalerOf(context);
    final extent = (scale.scale(14) + scale.scale(12)) * 1.4 + 22;
    _focus.onKeyEvent = (_, event) {
      final key = event.logicalKey;
      final keys = HardwareKeyboard.instance;
      if ((key != LogicalKeyboardKey.arrowDown &&
              key != LogicalKeyboardKey.arrowUp) ||
          keys.isControlPressed ||
          keys.isShiftPressed ||
          keys.isAltPressed ||
          keys.isMetaPressed ||
          !_input.value.composing.isCollapsed ||
          matches.isEmpty) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        setState(() => active =
            (active + (key == LogicalKeyboardKey.arrowDown ? 1 : -1))
                .clamp(0, matches.length - 1)
                .toInt());
        if (_scroll.hasClients) {
          final position = _scroll.position;
          final top = active * extent;
          final bottom = top + extent + 12;
          final offset = top < position.pixels
              ? top
              : (bottom > position.pixels + position.viewportDimension
                  ? bottom - position.viewportDimension
                  : position.pixels);
          _scroll
              .jumpTo(offset.clamp(0.0, position.maxScrollExtent).toDouble());
        }
      }
      return KeyEventResult.handled;
    };
    return desk.DialogKeys(
        autofocus: false,
        child: Center(
            child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 580, maxHeight: 460),
            decoration: BoxDecoration(
                color: desk.panel,
                border: Border.all(color: desk.rule),
                borderRadius: BorderRadius.circular(16)),
            child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                        child: Row(children: [
                          const Icon(Icons.search_rounded,
                              color: desk.quiet, size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                              child: TextField(
                            autofocus: true,
                            controller: _input,
                            focusNode: _focus,
                            style: desk.face(14),
                            decoration: InputDecoration.collapsed(
                                hintText: 'Find by file path or commit title',
                                hintStyle: desk.face(14, color: desk.quiet)),
                            onChanged: (value) => setState(() {
                              active = 0;
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              query = value
                                  .trim()
                                  .toLowerCase()
                                  .replaceAll('\\', '/');
                            }),
                            onSubmitted: (_) {
                              if (matches.isNotEmpty) {
                                Navigator.pop(context, matches[active].index);
                              }
                            },
                          )),
                          Text('${matches.length} of ${widget.entries.length}',
                              style: desk.face(12, color: desk.quiet)),
                          desk.SurfaceAction(
                              bare: true,
                              onPressed: () => Navigator.pop(context),
                              child: const Icon(Icons.close,
                                  semanticLabel: 'Close search', size: 16)),
                        ])),
                    const desk.Hairline(height: 0),
                    if (matches.isEmpty)
                      Padding(
                          padding: const EdgeInsets.all(26),
                          child: Text('No matching slices',
                              style: desk.face(14, color: desk.quiet)))
                    else
                      Flexible(
                          child: ListView.builder(
                        controller: _scroll,
                        itemExtent: extent,
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(6),
                        itemCount: matches.length,
                        itemBuilder: (_, row) {
                          final match = matches[row];
                          return Semantics(
                              selected: active == row,
                              child: desk.SurfaceAction(
                                selected: active == row,
                                bare: true,
                                onPressed: () =>
                                    Navigator.pop(context, match.index),
                                child: Row(children: [
                                  SizedBox(
                                      width: 36,
                                      child: Text(
                                          '${match.index + 1}'.padLeft(2, '0'),
                                          style: desk.face(12,
                                              color: desk.quiet))),
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        Text(widget.entries[match.index].title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: desk.face(14)),
                                        Text(match.path,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: desk.face(12,
                                                color: desk.quiet)),
                                      ])),
                                  if (row == active)
                                    const Icon(Icons.keyboard_return,
                                        size: 16, color: desk.accent),
                                ]),
                              ));
                        },
                      )),
                  ],
                )),
          ),
        )));
  }
}

class _PlanLine extends StatelessWidget {
  const _PlanLine(
      {required this.expanded,
      required this.onExpand,
      required this.index,
      required this.commit,
      required this.hunks,
      required this.selected,
      required this.onOpen});
  final bool expanded;
  final VoidCallback onExpand;
  final int index;
  final AtomicCommitUnit commit;
  final List<DiffHunk> hunks;
  final bool selected;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final files = {
      ...commit.changedFiles,
      ...hunks.map((hunk) => hunk.filePath),
    };
    final plus = hunks.fold<int>(0, (v, h) => v + h.additionsCount);
    final minus = hunks.fold<int>(0, (v, h) => v + h.deletionsCount);
    final rowInset = MediaQuery.sizeOf(context).height < 900 ? 9.0 : 11.0;
    final folders = files.map((path) {
      final normalized = path.replaceAll('\\', '/');
      final slash = normalized.lastIndexOf('/');
      return slash < 0 ? './' : normalized.substring(0, slash + 1);
    }).toSet();
    final label = commit.summary.replaceFirst(RegExp(r'^update +'), '');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ColoredBox(
          color: expanded || selected
              ? const Color(0xff282e39)
              : const Color(0xff1b1d20),
          child: Row(children: [
            Tooltip(
                message: expanded ? 'Hide file paths' : 'Show file paths',
                child: desk.SurfaceAction(
                    bare: true,
                    onPressed: onExpand,
                    padding: const EdgeInsets.fromLTRB(14, 16, 6, 16),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text((index + 1).toString().padLeft(2, '0'),
                          style: desk.face(12, color: desk.quiet)),
                      const SizedBox(width: 14),
                      Container(
                          width: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              color: const Color(0xff2b303b),
                              borderRadius: BorderRadius.circular(6)),
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(commit.type,
                              overflow: TextOverflow.ellipsis,
                              style: desk.face(12,
                                  color: const Color(0xffb4cdfc)))),
                    ]))),
            Expanded(
                child: Tooltip(
                    message: commit.conventionalTitle,
                    child: desk.SurfaceAction(
                        bare: true,
                        onPressed: onOpen,
                        padding: EdgeInsets.fromLTRB(6, rowInset, 14, rowInset),
                        child: Row(children: [
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        desk.face(14, weight: FontWeight.w600)),
                                const SizedBox(height: 3),
                                Text(
                                    selected
                                        ? '${_WindowsPlanJourneyState._fileCount(files.length)} · ${folders.join(' · ')}'
                                        : folders.join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: desk.face(12, color: desk.quiet)),
                                if (commit.description != null)
                                  Text(commit.description!,
                                      style: desk.face(12, color: desk.ember)),
                              ])),
                          if (selected)
                            Text('SELECTED',
                                style: desk.face(10, color: desk.accent)),
                          const SizedBox(width: 8),
                          Text('+$plus',
                              style: desk.face(12, color: desk.leaf)),
                          const SizedBox(width: 7),
                          Text('−$minus',
                              style: desk.face(12,
                                  color: const Color(0xffff9891))),
                        ])))),
          ])),
      if (expanded)
        Container(
            color: const Color(0xff21242b),
            padding: const EdgeInsets.fromLTRB(104, 8, 16, 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final file in files)
                SelectableText(file,
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.8,
                        color: Color(0xffc2c8d3)))
            ])),
    ]);
  }
}
