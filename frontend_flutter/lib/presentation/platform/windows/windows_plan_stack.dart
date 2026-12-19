import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/models/stack_dependency_graph.dart';
import '../../providers/workspace_provider.dart';
import 'windows_fluent_theme.dart';

/// Review view for the current local stack.
///
/// The view reads the daemon-backed workspace graph. Split operations are
/// submitted only with hunk data attached to the selected local commit.
class WindowsPlanStack extends ConsumerWidget {
  const WindowsPlanStack({
    super.key,
    this.checksFirst = false,
    this.onSuggestSplit,
    this.onViewWorkingChanges,
    this.onDeleteBranch,
    this.isDagMode = false,
    this.onToggleDagMode,
    this.onCreateNewSlice,
    this.onRunSplitChecks,
  });

  final bool checksFirst;
  final VoidCallback? onSuggestSplit;
  final VoidCallback? onViewWorkingChanges;
  final ValueChanged<String>? onDeleteBranch;
  final bool isDagMode;
  final ValueChanged<bool>? onToggleDagMode;
  final Future<AtomicCommitUnit?> Function({
    required AtomicCommitUnit currentSlice,
    required String newSliceTitle,
    required List<DiffHunk> selectedHunks,
  })? onCreateNewSlice;
  final ValueChanged<List<AtomicCommitUnit>>? onRunSplitChecks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(workspaceProvider);
    final commits = _orderedCommits(workspace.stackGraph.commits);
    final selectedId = commits.any((c) => c.id == workspace.selectedCommitId)
        ? workspace.selectedCommitId
        : commits.firstOrNull?.id;

    return ColoredBox(
      color: OttoColors.mainBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = commits.isEmpty || constraints.maxWidth < 600
              ? const EdgeInsets.symmetric(horizontal: 20, vertical: 28)
              : const EdgeInsets.fromLTRB(76, 28, 32, 28);
          final availableWidth = (constraints.maxWidth - padding.horizontal)
              .clamp(0.0, double.infinity)
              .toDouble();
          final contentWidth = (commits.isEmpty ? 600.0 : 840.0)
              .clamp(0.0, availableWidth)
              .toDouble();
          return SingleChildScrollView(
            padding: padding,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 56)
                    .clamp(0.0, double.infinity)
                    .toDouble(),
              ),
              child: Align(
                alignment:
                    commits.isEmpty ? Alignment.center : Alignment.topLeft,
                child: SizedBox(
                  width: contentWidth,
                  child: workspace.isLoading && commits.isEmpty
                      ? const _StackLoading()
                      : commits.isEmpty
                          ? _StackEmpty(
                              checksFirst: checksFirst,
                              fileCount: workspace.uncommittedDiffs
                                  .map((d) => d.filePath)
                                  .toSet()
                                  .length,
                              lines: workspace.uncommittedDiffs.fold<int>(
                                  0,
                                  (total, d) =>
                                      total + d.additions + d.deletions),
                              onSuggestSplit: onSuggestSplit,
                              onViewWorkingChanges: onViewWorkingChanges,
                              errorMessage: workspace.errorMessage,
                            )
                          : _StackContents(
                              repositoryName: workspace.repositoryName,
                              baseBranch: workspace.verifiedBranch.isNotEmpty
                                  ? workspace.verifiedBranch
                                  : workspace.currentBranch,
                              localBranches: workspace.localBranches.toSet(),
                              commits: commits,
                              selectedId: selectedId,
                              isDagMode: isDagMode,
                              onToggleDagMode: onToggleDagMode,
                              onDeleteBranch: onDeleteBranch,
                              onCreateNewSlice: onCreateNewSlice,
                              onRunSplitChecks: onRunSplitChecks,
                              onSelect: (id) => ref
                                  .read(workspaceProvider.notifier)
                                  .selectCommit(id),
                            ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static List<AtomicCommitUnit> _orderedCommits(
      List<AtomicCommitUnit> commits) {
    if (commits.isEmpty) return const [];
    try {
      return StackDependencyGraph(commits: commits).topologicalSort();
    } on StateError {
      // Keep the repository's actual commit order visible if its graph is
      // malformed; hiding the data would make the state harder to diagnose.
      return commits;
    }
  }
}

class _StackContents extends StatefulWidget {
  const _StackContents({
    required this.repositoryName,
    required this.baseBranch,
    required this.localBranches,
    required this.commits,
    required this.selectedId,
    required this.onSelect,
    required this.isDagMode,
    this.onToggleDagMode,
    this.onDeleteBranch,
    this.onCreateNewSlice,
    this.onRunSplitChecks,
  });

  final String repositoryName;
  final String baseBranch;
  final Set<String> localBranches;
  final List<AtomicCommitUnit> commits;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final bool isDagMode;
  final ValueChanged<bool>? onToggleDagMode;
  final ValueChanged<String>? onDeleteBranch;
  final Future<AtomicCommitUnit?> Function({
    required AtomicCommitUnit currentSlice,
    required String newSliceTitle,
    required List<DiffHunk> selectedHunks,
  })? onCreateNewSlice;
  final ValueChanged<List<AtomicCommitUnit>>? onRunSplitChecks;

  @override
  State<_StackContents> createState() => _StackContentsState();
}

enum _StackEditStep { stack, adjustment, complete }

class _StackContentsState extends State<_StackContents> {
  final _newSliceTitle = TextEditingController();
  _StackEditStep _editStep = _StackEditStep.stack;
  int _sourceIndex = 0;
  int _movedLines = 0;
  AtomicCommitUnit? _createdSlice;
  String? _splitError;
  bool _creatingSlice = false;
  final Set<String> _selectedSplitHunkIds = {};
  List<DiffHunk> get _availableSplitHunks {
    for (final commit in widget.commits) {
      if (commit.id == widget.selectedId) {
        return commit.includedHunks ?? const <DiffHunk>[];
      }
    }
    return const <DiffHunk>[];
  }

  List<DiffHunk> get _selectedSplitHunks => _availableSplitHunks
      .where((hunk) => _selectedSplitHunkIds.contains(hunk.id))
      .toList(growable: false);

  @override
  void dispose() {
    _newSliceTitle.dispose();
    super.dispose();
  }

  void _showStack() {
    setState(() {
      _editStep = _StackEditStep.stack;
      _createdSlice = null;
      _splitError = null;
      _creatingSlice = false;
      _selectedSplitHunkIds.clear();
      _newSliceTitle.clear();
    });
  }

  Future<void> _createSlice(AtomicCommitUnit current) async {
    final create = widget.onCreateNewSlice;
    final title = _newSliceTitle.text.trim();
    final allHunks = current.includedHunks ?? const <DiffHunk>[];
    final selectedHunks = _selectedSplitHunks;
    if (create == null ||
        title.isEmpty ||
        selectedHunks.isEmpty ||
        selectedHunks.length >= allHunks.length) {
      return;
    }
    setState(() {
      _creatingSlice = true;
      _splitError = null;
    });
    try {
      final created = await create(
        currentSlice: current,
        newSliceTitle: title,
        selectedHunks: List.unmodifiable(selectedHunks),
      );
      if (!mounted) return;
      if (created == null) {
        setState(() {
          _creatingSlice = false;
          _splitError = 'The new slice was not saved. The stack is unchanged.';
        });
        return;
      }
      setState(() {
        _createdSlice = created;
        _movedLines = selectedHunks.fold<int>(0,
            (total, hunk) => total + hunk.additionsCount + hunk.deletionsCount);
        _creatingSlice = false;
        _editStep = _StackEditStep.complete;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _creatingSlice = false;
        _splitError = 'Could not create the new slice: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex =
        widget.commits.indexWhere((commit) => commit.id == widget.selectedId);
    final selected = selectedIndex < 0 ? null : widget.commits[selectedIndex];
    if (selected != null && _editStep == _StackEditStep.adjustment) {
      final availableHunks = selected.includedHunks ?? const <DiffHunk>[];
      final selectedHunks = availableHunks
          .where((hunk) => _selectedSplitHunkIds.contains(hunk.id))
          .toList(growable: false);
      return _SplitAdjustment(
        sliceNumber: selectedIndex + 1,
        currentSlice: selected,
        availableHunks: availableHunks,
        selectedHunks: selectedHunks,
        selectedHunkIds: _selectedSplitHunkIds,
        titleController: _newSliceTitle,
        isCreating: _creatingSlice,
        errorMessage: _splitError,
        canCreate: widget.onCreateNewSlice != null,
        onToggleHunk: (hunk, isSelected) => setState(() {
          if (isSelected) {
            _selectedSplitHunkIds.add(hunk.id);
          } else {
            _selectedSplitHunkIds.remove(hunk.id);
          }
        }),
        onTitleChanged: () => setState(() {}),
        onCreate: () => _createSlice(selected),
        onCancel: _showStack,
      );
    }
    if (selected != null &&
        _editStep == _StackEditStep.complete &&
        _createdSlice != null) {
      return _StackEditOutcome(
        title: 'Slice split complete',
        subtitle: 'The stack order and check state reflect the new slice.',
        status: 'UPDATED',
        currentNumber: _sourceIndex + 1,
        selectedLines: _movedLines,
        onBackToStack: _showStack,
        onRunChecks: widget.onRunSplitChecks == null
            ? null
            : () => widget.onRunSplitChecks!([selected, _createdSlice!]),
      );
    }

    return Align(
      alignment: Alignment.topLeft,
      child: _StackList(
        repositoryName: widget.repositoryName,
        baseBranch: widget.baseBranch,
        localBranches: widget.localBranches,
        commits: widget.commits,
        selectedId: widget.selectedId,
        onSelect: widget.onSelect,
        isDagMode: widget.isDagMode,
        onToggleDagMode: widget.onToggleDagMode,
        onDeleteBranch: widget.onDeleteBranch,
        onSplitSelected: selected == null || widget.onCreateNewSlice == null
            ? null
            : () {
                _newSliceTitle.clear();
                setState(() {
                  _createdSlice = null;
                  _splitError = null;
                  _selectedSplitHunkIds.clear();
                  _sourceIndex = selectedIndex;
                  _editStep = _StackEditStep.adjustment;
                });
              },
      ),
    );
  }
}

class _SplitAdjustment extends StatelessWidget {
  final int sliceNumber;
  const _SplitAdjustment({
    required this.sliceNumber,
    required this.currentSlice,
    required this.availableHunks,
    required this.selectedHunks,
    required this.selectedHunkIds,
    required this.titleController,
    required this.isCreating,
    required this.errorMessage,
    required this.canCreate,
    required this.onToggleHunk,
    required this.onTitleChanged,
    required this.onCreate,
    required this.onCancel,
  });

  final AtomicCommitUnit currentSlice;
  final List<DiffHunk> availableHunks;
  final List<DiffHunk> selectedHunks;
  final Set<String> selectedHunkIds;
  final TextEditingController titleController;
  final bool isCreating;
  final String? errorMessage;
  final bool canCreate;
  final void Function(DiffHunk hunk, bool selected) onToggleHunk;
  final VoidCallback onTitleChanged;
  final VoidCallback onCreate;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final selectedLines = selectedHunks.fold<int>(
        0, (sum, hunk) => sum + hunk.additionsCount + hunk.deletionsCount);
    final selectedFiles = selectedHunks.map((hunk) => hunk.filePath).toSet();
    final title = titleController.text.trim();
    final validTitle = RegExp(
      r'^(feat|fix|refactor|perf|docs|test|chore|build|ci|revert)(\([^()\r\n]*[^()\s][^()\r\n]*\))?:\s*\S.*$',
      caseSensitive: false,
    ).hasMatch(title);
    final filesLabel = selectedFiles.isEmpty
        ? 'No selected changes'
        : selectedFiles.join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Split selected changes from slice #$sliceNumber',
            style: OttoTypography.heading),
        const SizedBox(height: 8),
        Text(
          'Move a selected hunk into its own slice while keeping the rest in #$sliceNumber.',
          style: OttoTypography.body
              .copyWith(color: OttoColors.foundationSecondaryText),
        ),
        const SizedBox(height: 20),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 420),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: const Color(0xFF222527),
            border: Border.all(color: const Color(0xFF3B4045)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _statusPill('PLAN ADJUSTMENT'),
              const SizedBox(height: 20),
              Text('Name the new slice', style: OttoTypography.subheading),
              const SizedBox(height: 10),
              Text(
                selectedLines == 0
                    ? 'Select changes from this slice while leaving at least one hunk in the current slice.'
                    : selectedHunks.length == availableHunks.length
                        ? 'Leave at least one hunk in the original slice.'
                        : '$selectedLines selected ${selectedLines == 1 ? "line" : "lines"} from #$sliceNumber will move to a new slice. The remaining changes stay in #$sliceNumber.',
                style: OttoTypography.body
                    .copyWith(color: OttoColors.foundationSecondaryText),
              ),
              const SizedBox(height: 18),
              _detailRow('Current slice',
                  '#$sliceNumber · ${currentSlice.conventionalTitle}'),
              _detailRow('Selected changes', filesLabel),
              const SizedBox(height: 10),
              Text('Choose hunks from this slice',
                  style: OttoTypography.control),
              const SizedBox(height: 4),
              if (availableHunks.isEmpty)
                Text(
                  'This slice does not include hunk details from the daemon. Refresh the stack before splitting it.',
                  key: const ValueKey('split-hunks-unavailable'),
                  style: OttoTypography.body.copyWith(
                    color: OttoColors.foundationSecondaryText,
                  ),
                )
              else
                ...availableHunks.map((hunk) {
                  final isSelected = selectedHunkIds.contains(hunk.id);
                  final changedLines =
                      hunk.additionsCount + hunk.deletionsCount;
                  return Material(
                    color: Colors.transparent,
                    child: CheckboxListTile(
                      key: ValueKey('split-hunk-${hunk.id}'),
                      value: isSelected,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        '${hunk.filePath} · ${hunk.header}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: OttoTypography.body,
                      ),
                      subtitle: Text(
                          '$changedLines changed ${changedLines == 1 ? "line" : "lines"}'),
                      onChanged: isCreating
                          ? null
                          : (value) => onToggleHunk(hunk, value ?? false),
                    ),
                  );
                }),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('new-slice-title'),
                controller: titleController,
                onChanged: (_) => onTitleChanged(),
                decoration: InputDecoration(
                  labelText: 'New slice title',
                  hintText: 'test(scope): describe the focused change',
                  errorText: title.isNotEmpty && !validTitle
                      ? 'Use a type and summary, such as docs: add notes'
                      : null,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(errorMessage!,
                    key: const ValueKey('slice-split-error'),
                    style: OttoTypography.body.copyWith(
                      color: OttoColors.dangerRed,
                    )),
              ],
              const SizedBox(height: 18),
              Wrap(spacing: 12, runSpacing: 8, children: [
                SizedBox(
                  width: 210,
                  height: 44,
                  child: FilledButton(
                    key: const ValueKey('create-new-slice'),
                    onPressed: isCreating ||
                            !validTitle ||
                            selectedHunks.isEmpty ||
                            selectedHunks.length >= availableHunks.length ||
                            !canCreate
                        ? null
                        : onCreate,
                    child: Text(
                        isCreating ? 'Creating slice…' : 'Create new slice'),
                  ),
                ),
                SizedBox(
                  width: 210,
                  height: 44,
                  child: OutlinedButton(
                    key: const ValueKey('cancel-slice-split'),
                    onPressed: isCreating ? null : onCancel,
                    child: const Text('Cancel'),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

class _StackEditOutcome extends StatelessWidget {
  const _StackEditOutcome({
    required this.title,
    required this.subtitle,
    required this.status,
    required this.currentNumber,
    required this.selectedLines,
    required this.onBackToStack,
    this.onRunChecks,
  });

  final String title;
  final String subtitle;
  final String status;
  final int currentNumber;
  final int selectedLines;
  final VoidCallback onBackToStack;

  final VoidCallback? onRunChecks;

  @override
  Widget build(BuildContext context) {
    final newNumber = currentNumber + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: OttoTypography.heading),
        const SizedBox(height: 8),
        Text(subtitle,
            style: OttoTypography.body
                .copyWith(color: OttoColors.foundationSecondaryText)),
        const SizedBox(height: 20),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: const Color(0xFF222527),
            border: Border.all(color: const Color(0xFF3B4045)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _statusPill(status),
              const SizedBox(height: 20),
              Text('Slice #$newNumber is ready',
                  style: OttoTypography.subheading),
              const SizedBox(height: 10),
              Text(
                  '$selectedLines selected ${selectedLines == 1 ? "line" : "lines"} moved from #$currentNumber into new slice #$newNumber. Run checks again for both slices.',
                  style: OttoTypography.body
                      .copyWith(color: OttoColors.foundationSecondaryText)),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                  key: const ValueKey('back-to-stack'),
                  onPressed: onBackToStack,
                  child: Text('Review updated stack'),
                ),
                OutlinedButton(
                  key: const ValueKey('run-split-checks'),
                  onPressed: onRunChecks,
                  child: const Text('Check both slices'),
                )
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

Widget _statusPill(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF1F4757),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(label,
          style: OttoTypography.caption.copyWith(color: OttoColors.accentCyan)),
    );

Widget _detailRow(String title, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 160,
          child: Text(title, style: OttoTypography.bodyStrong),
        ),
        Expanded(
          child: Text(value,
              style: OttoTypography.body
                  .copyWith(color: OttoColors.foundationSecondaryText)),
        ),
      ]),
    );

class _StackList extends StatelessWidget {
  const _StackList({
    required this.repositoryName,
    required this.baseBranch,
    required this.localBranches,
    required this.commits,
    required this.selectedId,
    required this.onSelect,
    required this.isDagMode,
    this.onToggleDagMode,
    this.onDeleteBranch,
    this.onSplitSelected,
  });

  final String repositoryName;
  final String baseBranch;
  final Set<String> localBranches;
  final List<AtomicCommitUnit> commits;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final bool isDagMode;
  final ValueChanged<bool>? onToggleDagMode;
  final ValueChanged<String>? onDeleteBranch;
  final VoidCallback? onSplitSelected;

  @override
  Widget build(BuildContext context) {
    final selectedIndex =
        commits.indexWhere((commit) => commit.id == selectedId);
    final selected = selectedIndex < 0 ? null : commits[selectedIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Stack', style: OttoTypography.subheading),
            ),
            if (onToggleDagMode != null)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Stack')),
                  ButtonSegment(value: true, label: Text('DAG')),
                ],
                selected: {isDagMode},
                showSelectedIcon: false,
                onSelectionChanged: (selection) =>
                    onToggleDagMode!(selection.first),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text('$repositoryName / $baseBranch',
            style: OttoTypography.metadata
                .copyWith(color: OttoColors.foundationSecondaryText)),
        const SizedBox(height: 20),
        if (isDagMode)
          _DependencyDag(
            commits: commits,
            selectedId: selectedId,
            onSelect: onSelect,
          )
        else
          for (final commit in commits) ...[
            _CommitRow(
              commit: commit,
              selected: commit.id == selectedId,
              canDeleteBranch: onDeleteBranch != null &&
                  localBranches.contains(commit.branchName) &&
                  commit.branchName != baseBranch,
              onDeleteBranch: onDeleteBranch == null
                  ? null
                  : () => onDeleteBranch!(commit.branchName),
              onTap: () => onSelect(commit.id),
            ),
            const SizedBox(height: 10),
          ],
        if (selected != null) ...[
          const SizedBox(height: 8),
          if (onSplitSelected != null &&
              (selected.includedHunks?.length ?? 0) > 1)
            OutlinedButton(
              key: const ValueKey('split-selected-changes'),
              onPressed: onSplitSelected,
              child: const Text('Split selected changes'),
            ),
        ],
      ],
    );
  }
}

/// Displays the real parent/child relationships in the current stack.
/// The columns are dependency depth, so sibling branches remain side by side.
class _DependencyDag extends StatelessWidget {
  const _DependencyDag({
    required this.commits,
    required this.selectedId,
    required this.onSelect,
  });

  final List<AtomicCommitUnit> commits;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final byId = {for (final commit in commits) commit.id: commit};
    final byBranch = {for (final commit in commits) commit.branchName: commit};
    final depthById = <String, int>{};
    int depth(AtomicCommitUnit commit, Set<String> visiting) {
      final cached = depthById[commit.id];
      if (cached != null) return cached;
      if (!visiting.add(commit.id)) return 0;
      final parent = commit.parentCommitId == null
          ? null
          : byId[commit.parentCommitId] ?? byBranch[commit.parentCommitId];
      final value = parent == null ? 0 : depth(parent, visiting) + 1;
      visiting.remove(commit.id);
      depthById[commit.id] = value;
      return value;
    }

    for (final commit in commits) {
      depth(commit, <String>{});
    }
    final maxDepth = depthById.values.fold<int>(0, (a, b) => a > b ? a : b);
    final levels = List.generate(maxDepth + 1, (_) => <AtomicCommitUnit>[]);
    for (final commit in commits) {
      levels[depthById[commit.id] ?? 0].add(commit);
    }
    const nodeWidth = 238.0;
    const columnWidth = 250.0;
    const columnGap = 44.0;
    const nodeHeight = 128.0;
    const rowGap = 24.0;
    const headerHeight = 30.0;
    final rows = levels.fold<int>(
        1, (max, level) => level.length > max ? level.length : max);
    final canvasWidth =
        levels.length * columnWidth + (levels.length - 1) * columnGap;
    final canvasHeight = headerHeight + rows * (nodeHeight + rowGap) - rowGap;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: 18, bottom: 20),
          child: SizedBox(
            width: canvasWidth,
            height: canvasHeight,
            child: CustomPaint(
              painter: _DagDependencyPainter(
                commits: commits,
                depthById: depthById,
                rowIndexById: {
                  for (var depth = 0; depth < levels.length; depth++)
                    for (var row = 0; row < levels[depth].length; row++)
                      levels[depth][row].id: row,
                },
                nodeWidth: nodeWidth,
                columnWidth: columnWidth,
                columnGap: columnGap,
                nodeHeight: nodeHeight,
                rowGap: rowGap,
                headerHeight: headerHeight,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var level = 0; level < levels.length; level++)
                    SizedBox(
                      width: columnWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: headerHeight,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Text(
                                level == 0 ? 'Base' : 'Depends · ${level + 1}',
                                style: OttoTypography.caption.copyWith(
                                  color: OttoColors.foundationSecondaryText,
                                ),
                              ),
                            ),
                          ),
                          for (var row = 0;
                              row < levels[level].length;
                              row++) ...[
                            SizedBox(
                              width: nodeWidth,
                              height: nodeHeight,
                              child: _DagCommitNode(
                                commit: levels[level][row],
                                selected: levels[level][row].id == selectedId,
                                onTap: () => onSelect(levels[level][row].id),
                              ),
                            ),
                            if (row < levels[level].length - 1)
                              const SizedBox(height: rowGap),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DagDependencyPainter extends CustomPainter {
  const _DagDependencyPainter({
    required this.commits,
    required this.depthById,
    required this.rowIndexById,
    required this.nodeWidth,
    required this.columnWidth,
    required this.columnGap,
    required this.nodeHeight,
    required this.rowGap,
    required this.headerHeight,
  });

  final List<AtomicCommitUnit> commits;
  final Map<String, int> depthById;
  final Map<String, int> rowIndexById;
  final double nodeWidth;
  final double columnWidth;
  final double columnGap;
  final double nodeHeight;
  final double rowGap;
  final double headerHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final byId = {for (final commit in commits) commit.id: commit};
    final byBranch = {for (final commit in commits) commit.branchName: commit};
    final linePaint = Paint()
      ..color = const Color(0xff63747b)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final arrowPaint = Paint()
      ..color = const Color(0xff63747b)
      ..style = PaintingStyle.fill;

    for (final child in commits) {
      final parentKey = child.parentCommitId;
      if (parentKey == null) continue;
      final parent = byId[parentKey] ?? byBranch[parentKey];
      if (parent == null) continue;
      final parentDepth = depthById[parent.id] ?? 0;
      final childDepth = depthById[child.id] ?? 0;
      if (childDepth <= parentDepth) continue;
      final parentRow = rowIndexById[parent.id] ?? 0;
      final childRow = rowIndexById[child.id] ?? 0;
      final start = Offset(
        parentDepth * (columnWidth + columnGap) + nodeWidth,
        headerHeight + parentRow * (nodeHeight + rowGap) + nodeHeight / 2,
      );
      final end = Offset(
        childDepth * (columnWidth + columnGap) - 8,
        headerHeight + childRow * (nodeHeight + rowGap) + nodeHeight / 2,
      );
      final middleX = (start.dx + end.dx) / 2;
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(middleX, start.dy)
        ..lineTo(middleX, end.dy)
        ..lineTo(end.dx, end.dy);
      canvas.drawPath(path, linePaint);
      canvas.drawPath(
        Path()
          ..moveTo(end.dx, end.dy)
          ..lineTo(end.dx - 5, end.dy - 3.5)
          ..lineTo(end.dx - 5, end.dy + 3.5)
          ..close(),
        arrowPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DagDependencyPainter oldDelegate) => true;
}

class _DagCommitNode extends StatelessWidget {
  const _DagCommitNode({
    required this.commit,
    required this.selected,
    required this.onTap,
  });

  final AtomicCommitUnit commit;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label:
            '${commit.conventionalTitle}, depends on ${commit.parentCommitId ?? "base branch"}, branch ${commit.branchName}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Ink(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: selected ? OttoColors.surface : OttoColors.raisedRow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF426575)
                      : OttoColors.foundationDivider,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(commit.conventionalTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: OttoTypography.bodyStrong),
                  const SizedBox(height: 5),
                  Text(commit.branchName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: OttoTypography.code
                          .copyWith(color: OttoColors.foundationSecondaryText)),
                  const SizedBox(height: 8),
                  Text(
                    '${commit.changedFiles.length} ${commit.changedFiles.length == 1 ? 'file' : 'files'} · +${commit.additions} −${commit.deletions}',
                    style: OttoTypography.caption.copyWith(
                      color: OttoColors.foundationSecondaryText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _CommitRow extends StatelessWidget {
  const _CommitRow({
    required this.commit,
    required this.selected,
    this.canDeleteBranch = false,
    this.onDeleteBranch,
    required this.onTap,
  });

  final AtomicCommitUnit commit;
  final bool selected;
  final bool canDeleteBranch;
  final VoidCallback? onDeleteBranch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final border =
        selected ? const Color(0xFF426575) : OttoColors.foundationDivider;
    return Semantics(
      button: true,
      selected: selected,
      label: '${commit.conventionalTitle}, branch ${commit.branchName}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            height: 58,
            decoration: BoxDecoration(
              color: selected ? OttoColors.surface : OttoColors.raisedRow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${commit.prNumber == null ? '' : '#${commit.prNumber}  '}${commit.conventionalTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OttoTypography.bodyStrong,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          commit.branchName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OttoTypography.code.copyWith(
                              color: OttoColors.foundationSecondaryText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (commit.isPushed ||
                      (commit.status != CommitStatus.draft &&
                          commit.status != CommitStatus.readyToPush))
                    _StatusBadge(status: commit.status)
                  else if (selected)
                    Text('Selected',
                        style: OttoTypography.caption
                            .copyWith(color: OttoColors.accentCyan)),
                  if (canDeleteBranch) ...[
                    const SizedBox(width: 4),
                    PopupMenuButton<String>(
                      tooltip: 'Branch actions',
                      onSelected: (action) {
                        if (action == 'delete') onDeleteBranch?.call();
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete local branch'),
                        ),
                      ],
                      icon: const Icon(
                        Icons.more_horiz,
                        size: 18,
                        color: OttoColors.foundationSecondaryText,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final CommitStatus status;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      CommitStatus.draft => 'Draft',
      CommitStatus.inReview => 'In review',
      CommitStatus.readyToPush => 'Proposed',
      CommitStatus.pushed => 'Pushed',
      CommitStatus.pushFailed => 'Push failed',
      CommitStatus.pushUnknown => 'Push unknown',
      CommitStatus.pushPendingPr => 'PR pending',
      CommitStatus.merged => 'Merged',
      CommitStatus.conflicted => 'Conflict',
    };
    final color = status == CommitStatus.conflicted
        ? OttoColors.dangerRed
        : status == CommitStatus.merged
            ? OttoColors.statusGreen
            : OttoColors.accentCyan;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF28292B),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: OttoTypography.caption.copyWith(color: color)),
    );
  }
}

class _StackLoading extends StatelessWidget {
  const _StackLoading();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.foundationDivider),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Loading stack…', style: OttoTypography.subheading),
                  const SizedBox(height: 6),
                  Text('Reading commits and PR status.',
                      style: OttoTypography.body
                          .copyWith(color: OttoColors.foundationSecondaryText)),
                ],
              ),
            ),
          ],
        ),
      );
}

class _StackEmpty extends StatelessWidget {
  final bool checksFirst;
  const _StackEmpty({
    required this.checksFirst,
    required this.fileCount,
    required this.lines,
    required this.onSuggestSplit,
    required this.onViewWorkingChanges,
    required this.errorMessage,
  });

  final int fileCount;
  final int lines;
  final VoidCallback? onSuggestSplit;
  bool get hasChanges => fileCount > 0;
  final VoidCallback? onViewWorkingChanges;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final title = errorMessage != null
        ? 'Stack status unavailable'
        : checksFirst
            ? 'Checks'
            : 'Empty stack';
    final body = errorMessage ??
        (checksFirst
            ? "Create a commit slice from working changes, then select it to run checks."
            : (hasChanges
                ? 'Review your changed files to create the first slice.'
                : 'This stack shows proposed changes. Completed commits are in your local Git history.'));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: OttoTypography.heading),
        if (errorMessage == null) ...[
          const SizedBox(height: 12),
          Text(checksFirst ? 'No slice to check' : 'No pending slices',
              style: OttoTypography.subheading),
        ],
        const SizedBox(height: 8),
        Text(body,
            style: OttoTypography.body
                .copyWith(color: OttoColors.foundationSecondaryText)),
        if (!hasChanges &&
            errorMessage == null &&
            onViewWorkingChanges != null) ...[
          const SizedBox(height: 16),
          FilledButton(
              onPressed: onViewWorkingChanges,
              child: const Text('View working changes')),
        ],
        if (hasChanges && onViewWorkingChanges != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: OttoColors.surface,
                borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Expanded(
                  child: Text('Working changes',
                      style: OttoTypography.bodyStrong)),
              Text(
                  '$fileCount ${fileCount == 1 ? "file" : "files"}  ·  $lines ${lines == 1 ? "line" : "lines"}',
                  style: OttoTypography.caption
                      .copyWith(color: OttoColors.accentCyan)),
            ]),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 12, runSpacing: 8, children: [
            FilledButton(
              onPressed: onViewWorkingChanges,
              style: FilledButton.styleFrom(
                backgroundColor: OttoColors.accentCyan,
                foregroundColor: OttoColors.textOnAccent,
              ),
              child: const Text('View working changes'),
            ),
            if (onSuggestSplit != null && errorMessage == null)
              OutlinedButton(
                  onPressed: onSuggestSplit,
                  child: const Text('Ask Otto to suggest a split')),
          ]),
        ],
      ],
    );
  }
}
