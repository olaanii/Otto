import 'dart:convert';
import 'package:flutter/material.dart';
import 'check_status_text.dart';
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
    if (widget.reopenedPrompt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reopenPrompt();
      });
    }
  }

  @override
  void didUpdateWidget(covariant WindowsPlanJourney oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = oldWidget.promptSessionId != widget.promptSessionId;
    final instructionsChanged =
        oldWidget.initialInstructions != widget.initialInstructions;
    final reopenChanged = widget.reopenedPrompt && !oldWidget.reopenedPrompt;
    final resetForNewSession = sessionChanged && !widget.reopenedPrompt;
    if (instructionsChanged || sessionChanged || reopenChanged) {
      _instructions.text = widget.initialInstructions;
      _error = null;
      _validationState = null;
      _proposal = const [];
      _proposalHunks = const {};
      _selectedSliceId = null;
      _inspectingSlice = null;
      _snapshot = null;
      _checkResult = null;
      _checkResultSliceId = null;
      _runningChecks = false;
      _checkCancellation?.cancel();
      _checkCancellation = null;
      _messageOverrides.clear();
      _editingMessageId = null;
      _editingReturnState = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.initialInstructions.trim().isNotEmpty) {
          if (widget.reopenedPrompt &&
              (reopenChanged || sessionChanged || instructionsChanged)) {
            _reopenPrompt();
          } else if (resetForNewSession) {
            _refine();
          } else {
            _refine();
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _checkCancellation?.cancel();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _runChecks(String sliceId, List<DiffHunk> hunks) async {
    if (_runningChecks) return;
    // Check runs are tied to the proposal snapshot. Refresh the repository
    // before each run (including retries) so a stale in-memory diff cannot
    // silently broaden the selected slice or validate different contents.
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted) return;
    final currentWorkspace = ref.read(workspaceProvider);
    if (_snapshot == null ||
        _snapshot != workingSnapshotSignature(currentWorkspace)) {
      final files = hunks.map((hunk) => hunk.filePath).toSet().toList()..sort();
      setState(() {
        _checkResultSliceId = sliceId;
        _checkResult = SliceCheckResult(
          status: SliceCheckStatus.unavailable,
          summary:
              'The working snapshot changed. Review the selected slice and analyze it again before running checks.',
          command: '',
          output: '',
          checkedFiles: files,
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
          checkedFiles: files,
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
    // Refresh before comparing or re-running analysis. A reopened scope is only
    // a hint until the repository and the exact saved snapshot are confirmed.
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted) return;
    final savedScope = widget.selectedScopeSnapshot;
    if (savedScope == null) {
      await _refine();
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
    await _refine(restoreScope: savedScope);
  }

  Future<void> _showTestOutput() async {
    final result = _checkResult;
    if (result == null) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xff242628),
        title: const Text('Selected slice test output'),
        content: SizedBox(
          width: 680,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
    bool defaults = false,
    LocalPromptSelectedScopeSnapshot? restoreScope,
  }) async {
    if (_running) return;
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
    _emitLifecycle(
      AgentChatLifecycleKind.analysisStarted,
      defaults
          ? 'Analyzing the working changes with Otto’s default grouping.'
          : 'Analyzing the working changes for: ${_instructions.text.trim()}',
    );
    final results = await ref
        .read(llmSelectorProvider.notifier)
        .refineUncommittedDiffs(
            instructions: defaults ? null : _instructions.text.trim(),
            baseBranch: widget.baseBranch);
    if (!mounted) return;
    final error = ref.read(llmSelectorProvider).errorMessage;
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
    } else {
      final selected =
          _proposal.map((slice) => slice.conventionalTitle).join('; ');
      final scope = _selectedSliceId == null
          ? null
          : _scopeSnapshot(
              sliceId: _selectedSliceId!,
              hunks: _proposalHunks[_selectedSliceId!] ?? const [],
              workspace: ref.read(workspaceProvider),
            );
      _emitLifecycle(
        AgentChatLifecycleKind.analysisCompleted,
        'Analysis proposed ${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'}${selected.isEmpty ? '' : ': $selected'}.',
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
    if (testFiles.isNotEmpty &&
        !(_checkResultSliceId == commit.id && _checkResult?.passed == true)) {
      setState(() {
        _inspectingSlice = index;
        final checkForThisSlice =
            _checkResultSliceId == commit.id ? _checkResult : null;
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
    if (_snapshot != workingSnapshotSignature(ref.read(workspaceProvider))) {
      setState(() => _error =
          'The working tree changed while the approval dialog was open. Analyze it again before committing.');
      _emitLifecycle(
        AgentChatLifecycleKind.snapshotChanged,
        'The working tree changed while the approval dialog was open. Analyze it again before committing.',
      );
      return;
    }
    setState(() {
      _committing = true;
      _error = null;
    });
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
    final workspace = ref.watch(workspaceProvider);
    final llm = ref.watch(llmSelectorProvider);
    final changed =
        _snapshot != null && _snapshot != workingSnapshotSignature(workspace);
    final analyzing = !_editing && _running;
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
        _checkResultSliceId == inspected?.id ? _checkResult : null;
    final adds =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.additions);
    final dels =
        workspace.uncommittedDiffs.fold<int>(0, (n, f) => n + f.deletions);
    final summary =
        '${_fileCount(workspace.uncommittedDiffs.length)} · +$adds −$dels';
    final title = analyzing
        ? 'Analyzing the working tree'
        : inspecting
            ? 'Inspect slice ${_inspectingSlice! + 1} of ${_proposal.length}'
            : showProposal
                ? '${_proposal.length} commit ${_proposal.length == 1 ? 'slice' : 'slices'} proposed'
                : 'Describe how the changes should be committed';
    final subtitle = analyzing
        ? '${llm.selectedProvider.name} is reading the current diff and grouping related changes.'
        : inspecting
            ? 'Check the suggested commit message and the changes it will include.'
            : showProposal
                ? 'Review the grouping before committing. Your working files have not changed.'
                : 'Otto uses your instructions to group the changes in this working tree.';
    const fg = Color(0xfff2f5f7);
    const muted = Color(0xffa8b0b5);
    const cyan = Color(0xff60cdff);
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
        SizedBox(
            height: 44,
            child: FilledButton(
                onPressed: callback,
                style: FilledButton.styleFrom(
                    backgroundColor: primary ? cyan : const Color(0xff222527),
                    foregroundColor: primary ? const Color(0xff17232a) : fg,
                    side: primary
                        ? BorderSide.none
                        : const BorderSide(color: Color(0xff8f8f8f)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8))),
                child: Text(label)));
    return Container(
        color: const Color(0xff16181a),
        child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(42, 34, 42, 24),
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
                              : 'SESSION · NEW STACK',
                      style: style(11, color: cyan, weight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Text(title, style: style(28, weight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  Text(subtitle, style: style(15, color: muted)),
                  const SizedBox(height: 12),
                  Container(
                      constraints: const BoxConstraints(minHeight: 420),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 22),
                      decoration: BoxDecoration(
                          color: const Color(0xff222527),
                          border: Border.all(color: const Color(0xff3b4045)),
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
                                  border: Border.all(
                                      color: const Color(0xff3b4045)),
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
                                if (_runningChecks)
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
                              for (var i = 0; i < _proposal.length; i++) ...[
                                InkWell(
                                  onTap: () =>
                                      setState(() => _inspectingSlice = i),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12, horizontal: 8),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(children: [
                                            Expanded(
                                                child: Text(
                                                    (_messageOverrides[
                                                                _proposal[i]
                                                                    .id] ??
                                                            _proposal[i])
                                                        .conventionalTitle,
                                                    style: style(15,
                                                        weight:
                                                            FontWeight.w700))),
                                            if (_selectedSliceId ==
                                                _proposal[i].id)
                                              Text('SELECTED',
                                                  style: style(10,
                                                      color: cyan,
                                                      weight: FontWeight.w600)),
                                          ]),
                                          const SizedBox(height: 5),
                                          Text(
                                              _proposalHunks[_proposal[i].id]!
                                                  .map((hunk) => hunk.filePath)
                                                  .toSet()
                                                  .join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: style(11, color: muted)),
                                          const SizedBox(height: 3),
                                          Text(
                                              '${_fileCount(_proposalHunks[_proposal[i].id]!.map((h) => h.filePath).toSet().length)} · +${_proposalHunks[_proposal[i].id]!.fold<int>(0, (n, h) => n + h.additionsCount)} −${_proposalHunks[_proposal[i].id]!.fold<int>(0, (n, h) => n + h.deletionsCount)}${_proposal[i].description == null ? '' : ' · ${_proposal[i].description}'}',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: style(13)),
                                        ]),
                                  ),
                                ),
                                if (i < _proposal.length - 1)
                                  const Divider(
                                      color: Color(0xff54c7f2), height: 1)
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
                                      _committing || changed || _runningChecks
                                          ? null
                                          : _approveSelectedSlice,
                                      primary: true),
                                action('Review working changes',
                                    widget.onKeepWorking),
                                action('Refine instructions',
                                    _committing ? null : _beginInstructionEdit),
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
                              const SizedBox(height: 14),
                              Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 12),
                                  decoration: BoxDecoration(
                                      color: const Color(0xff282828),
                                      border: Border.all(
                                          color: const Color(0xff3b4045)),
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
                                Text(
                                    changed
                                        ? 'The working tree changed. Analyze it again before reviewing proposals.'
                                        : _error!,
                                    style: style(13,
                                        color: const Color(0xffffb4a9)))
                              ],
                              const SizedBox(height: 14),
                              Wrap(spacing: 12, runSpacing: 8, children: [
                                action('Refine with AI', () => _refine(),
                                    primary: true),
                                action('Use default grouping',
                                    () => _refine(defaults: true)),
                                if (_editingReturnState != null)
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
