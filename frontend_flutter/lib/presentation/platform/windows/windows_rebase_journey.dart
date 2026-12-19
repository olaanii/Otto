import 'package:flutter/material.dart';
import 'workspace_split.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/atomic_commit_unit.dart';
import '../../providers/rebase_canvas_provider.dart';
import '../../providers/workspace_provider.dart';

/// Review and prepare an order for the current local commit stack.
///
/// Otto prepares a todo plan only. Git owns execution and conflict detection,
/// so this surface never reports a conflict-free preflight.
class WindowsRebaseJourney extends ConsumerWidget {
  const WindowsRebaseJourney({
    super.key,
    this.onViewWorkingChanges,
    this.onChooseBranch,
    this.onViewDependencies,
    this.onReviewStatus,
  });

  final VoidCallback? onViewWorkingChanges;
  final VoidCallback? onChooseBranch;
  final VoidCallback? onViewDependencies;
  final VoidCallback? onReviewStatus;

  static const _canvas = Color(0xff202020);
  static const _panel = Color(0xff2b2b2b);
  static const _divider = Color(0xff363636);
  static const _text = Color(0xfff3f3f3);
  static const _muted = Color(0xffb8b8b8);
  static const _accent = Color(0xff60cdff);
  static const _warning = Color(0xfffce100);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<WorkspaceState>(workspaceProvider, (previous, next) {
      if (previous != null &&
          (previous.repositoryPath != next.repositoryPath ||
              previous.currentBranch != next.currentBranch ||
              previous.verifiedBranch != next.verifiedBranch ||
              previous.stackGraph.commits.map((c) => c.id).join('|') !=
                  next.stackGraph.commits.map((c) => c.id).join('|'))) {
        ref.read(rebaseCanvasProvider.notifier).reset();
      }
    });
    final workspace = ref.watch(workspaceProvider);
    final rebase = ref.watch(rebaseCanvasProvider);
    final commitsById = {for (final c in workspace.stackGraph.commits) c.id: c};
    final ordered = [
      for (final id in rebase.orderedCommitIds)
        if (commitsById.containsKey(id)) commitsById[id]!,
    ];
    final valid = rebase.isValid &&
        workspace.stackGraph.isValidOrder(rebase.orderedCommitIds);

    if (rebase.isPlanPreparationFailed) {
      return _planPreparationError(context, ref);
    }
    if (rebase.isPlanPrepared) {
      return _preparedPlan(
        context,
        ref,
        repositoryName: workspace.repositoryName,
        baseBranch: rebase.baseBranch,
        commits: ordered,
        actions: rebase.commitActions,
      );
    }
    if (rebase.isReviewingPlan) {
      return _proposedOrder(
        context,
        ref,
        repositoryName: workspace.repositoryName,
        baseBranch: rebase.baseBranch,
        commits: ordered,
        actions: rebase.commitActions,
      );
    }
    final selectedCommit = commitsById[rebase.selectedCommitId];
    final selectedIndex = selectedCommit == null
        ? -1
        : ordered.indexWhere((commit) => commit.id == selectedCommit.id);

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
              border: Border(bottom: BorderSide(color: _divider)),
            ),
            child: const Text('Rebase canvas',
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
          ),
          Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              final narrow = constraints.maxWidth < 760;
              final list = _commitList(
                context,
                ref,
                ordered,
                loading: workspace.isLoading,
                repositoryName: workspace.repositoryName,
                branch: workspace.verifiedBranch.isNotEmpty
                    ? workspace.verifiedBranch
                    : workspace.currentBranch,
              );
              final inspector = _inspector(
                context,
                ref,
                repositoryName: workspace.repositoryName,
                branch: workspace.verifiedBranch.isEmpty
                    ? workspace.currentBranch
                    : workspace.verifiedBranch,
                commitCount: ordered.length,
                visibleCommitCount: rebase.visibleCommitCount,
                valid: valid,
                rebasing: rebase.isRebasing,
                baseBranch: rebase.baseBranch,
                invalidBaseBranch: workspace.localBranches.isNotEmpty &&
                    !workspace.localBranches.contains(rebase.baseBranch),
                choosingBaseBranch: rebase.isChoosingBaseBranch,
                branchOptions: {
                  if (workspace.localBranches.isNotEmpty)
                    ...workspace.localBranches,
                  if (workspace.verifiedBranch.isNotEmpty)
                    workspace.verifiedBranch
                  else
                    workspace.currentBranch,
                }.toList(),
                onChooseBase: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .showBaseBranchChooser(),
                onSelectBase: (branch) => ref
                    .read(rebaseCanvasProvider.notifier)
                    .selectBaseBranch(branch),
                onHighlightBase: (branch) => ref
                    .read(rebaseCanvasProvider.notifier)
                    .highlightBaseBranch(branch),
                onCancelBase: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .closeBaseBranchChooser(),
                selectedCommit: selectedCommit,
                selectedCommitIndex: selectedIndex,
                selectedAction: selectedCommit == null
                    ? null
                    : rebase.commitActions[selectedCommit.id] ?? 'pick',
                choosingCommitAction: rebase.isChoosingCommitAction,
                onChooseAction: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .showCommitActionChooser(),
                onSelectAction: (action) {
                  if (selectedCommit != null) {
                    ref
                        .read(rebaseCanvasProvider.notifier)
                        .setCommitAction(selectedCommit.id, action);
                  }
                },
                onCancelAction: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .closeCommitActionChooser(),
                onLoadMore: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .showNextCommitPage(),
                onChooseBranch: onChooseBranch,
                hasWorkingChanges: workspace.uncommittedDiffs.isNotEmpty,
                onViewWorkingChanges: onViewWorkingChanges,
                onPreview: () =>
                    ref.read(rebaseCanvasProvider.notifier).preparePlan(),
              );
              if (narrow) {
                return ListView(padding: const EdgeInsets.all(24), children: [
                  SizedBox(height: 300, child: list),
                  const SizedBox(height: 16),
                  // The inspector contains Columns with Spacer/Expanded. A
                  // ListView gives children unbounded height, which caused a
                  // Flex layout exception and left the narrow rebase canvas
                  // visually blank. Keep it scrollable while giving the
                  // inspector a finite viewport.
                  SizedBox(height: 320, child: inspector),
                ]);
              }
              return WorkspaceSplit(initialWidth: 320, children: [
                Expanded(child: list),
                SizedBox(width: 320, child: inspector),
              ]);
            }),
          ),
          if (rebase.errorMessage != null)
            _OutcomeBanner(
              title: rebase.errorMessage!.toLowerCase().contains('conflict')
                  ? 'Merge conflict'
                  : 'Rebase blocked',
              message: _friendlyError(rebase.errorMessage!),
              onViewDependencies:
                  rebase.errorMessage!.contains('No stack order was changed')
                      ? onViewDependencies
                      : null,
              onViewConflict: onViewWorkingChanges,
              onCheckResolution:
                  rebase.errorMessage!.toLowerCase().contains('conflict')
                      ? () async {
                          await ref
                              .read(workspaceProvider.notifier)
                              .refreshWorkspace();
                          ref.read(rebaseCanvasProvider.notifier).reset();
                        }
                      : null,
              onDismiss: () => ref.read(rebaseCanvasProvider.notifier).reset(),
            )
          else if (!rebase.isDirty &&
              !rebase.isRebasing &&
              rebase.orderedCommitIds.isNotEmpty)
            const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _commitList(
    BuildContext context,
    WidgetRef ref,
    List<AtomicCommitUnit> commits, {
    required bool loading,
    required String repositoryName,
    required String branch,
  }) {
    final state = ref.watch(rebaseCanvasProvider);
    if (commits.isEmpty) {
      if (loading) {
        return const Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
                width: 20,
                height: 20,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: _accent)),
            SizedBox(height: 12),
            Text('Loading rebase stack',
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
          ]),
        );
      }
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: _panel,
            border: Border.all(color: _divider),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.layers_outlined, size: 18, color: _muted),
            const SizedBox(height: 12),
            const Text('No stack slices available',
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _text)),
            const SizedBox(height: 6),
            const Text(
                'Organize working changes to prepare a stack, or choose another branch.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onChooseBranch,
              style: FilledButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: const Color(0xff101820)),
              child: const Text('Choose branch'),
            ),
          ]),
        ),
      );
    }
    final visibleCommits = commits
        .take(state.visibleCommitCount.clamp(1, commits.length).toInt())
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(76, 31, 24, 8),
        child: Text('Commit order',
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _text)),
      ),
      Padding(
        padding: EdgeInsets.only(left: 76, bottom: 14),
        child: Text(
            repositoryName.isEmpty ? branch : '$repositoryName / $branch',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _muted)),
      ),
      Expanded(
        child: ReorderableListView.builder(
          padding: const EdgeInsets.fromLTRB(76, 0, 28, 24),
          itemCount: visibleCommits.length,
          buildDefaultDragHandles: false,
          onReorder: state.isRebasing
              ? (_, __) {}
              : (oldIndex, newIndex) {
                  if (oldIndex >= visibleCommits.length ||
                      newIndex > visibleCommits.length) return;
                  ref
                      .read(rebaseCanvasProvider.notifier)
                      .reorderCommit(oldIndex, newIndex);
                },
          itemBuilder: (context, index) {
            final commit = visibleCommits[index];
            final selected = state.selectedCommitId == commit.id;
            final action = state.commitActions[commit.id] ?? 'pick';
            return ReorderableDragStartListener(
              key: ValueKey(commit.id),
              index: index,
              child: InkWell(
                onTap: () => ref
                    .read(rebaseCanvasProvider.notifier)
                    .selectCommit(commit.id),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 58,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xff343b3e) : _panel,
                    border: Border.all(color: selected ? _accent : _divider),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                                '#${commit.prNumber ?? index + 1}  ${commit.conventionalTitle}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: _text)),
                            Text(commit.branchName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 12,
                                    color: _muted)),
                          ]),
                    ),
                    if (action != 'pick')
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xff3a3a3a),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(action.toUpperCase(),
                            style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: _muted)),
                      ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
      if (visibleCommits.length < commits.length)
        const Padding(
          padding: EdgeInsets.only(left: 76, bottom: 14),
          child: Text('Showing a sample of this stack',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 11, color: _muted)),
        ),
    ]);
  }

  Widget _inspector(BuildContext context, WidgetRef ref,
      {required String repositoryName,
      required String branch,
      required int commitCount,
      required int visibleCommitCount,
      required bool valid,
      required bool rebasing,
      required String baseBranch,
      required bool invalidBaseBranch,
      required bool choosingBaseBranch,
      required List<String> branchOptions,
      required VoidCallback onChooseBase,
      required ValueChanged<String> onSelectBase,
      required ValueChanged<String> onHighlightBase,
      required VoidCallback onCancelBase,
      required AtomicCommitUnit? selectedCommit,
      required int selectedCommitIndex,
      required String? selectedAction,
      required bool choosingCommitAction,
      required VoidCallback onChooseAction,
      required ValueChanged<String> onSelectAction,
      required VoidCallback onCancelAction,
      required VoidCallback onLoadMore,
      required VoidCallback? onChooseBranch,
      required bool hasWorkingChanges,
      required VoidCallback? onViewWorkingChanges,
      required VoidCallback onPreview}) {
    final state = ref.watch(rebaseCanvasProvider);
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: _divider))),
      child: hasWorkingChanges
          ? _workingTreeWarning(
              onBackToStack: () =>
                  ref.read(rebaseCanvasProvider.notifier).clearSelectedCommit(),
              onViewWorkingChanges: onViewWorkingChanges,
            )
          : invalidBaseBranch
              ? _invalidBaseBranch(
                  baseBranch: baseBranch,
                  onChooseAnother: onChooseBase,
                )
              : choosingBaseBranch
                  ? _baseBranchChooser(
                      baseBranch: baseBranch,
                      branchOptions: branchOptions,
                      onSelectBase: onSelectBase,
                      onHighlightBase: onHighlightBase,
                      onCancel: onCancelBase,
                    )
                  : choosingCommitAction && selectedCommit != null
                      ? _commitActionChooser(
                          commit: selectedCommit,
                          currentAction: selectedAction ?? 'pick',
                          canSquash: selectedCommitIndex > 0,
                          onChoose: onSelectAction,
                          onCancel: onCancelAction,
                        )
                      : selectedCommit != null
                          ? _selectedCommitInspector(
                              selectedCommit,
                              selectedCommitIndex,
                              selectedAction ?? 'pick',
                              onChooseAction,
                            )
                          : commitCount == 0
                              ? const Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Rebase canvas',
                                        style: TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: 20,
                                            fontWeight: FontWeight.w600,
                                            color: _text)),
                                    SizedBox(height: 28),
                                    Text('No stack slices available',
                                        style: TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: 12,
                                            color: _muted)),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                      Text(
                                          state.isDirty
                                              ? state.planUpdateTitle ??
                                                  'Rebase plan changed'
                                              : 'Rebase canvas',
                                          style: const TextStyle(
                                              fontFamily: 'Inter',
                                              fontSize: 20,
                                              fontWeight: FontWeight.w600,
                                              color: _text)),
                                      const SizedBox(height: 28),
                                      if (state.isDirty)
                                        Text(
                                            state.planUpdateMessage ??
                                                'Review the updated rebase plan.',
                                            style: const TextStyle(
                                                fontFamily: 'Inter',
                                                fontSize: 12,
                                                color: _muted))
                                      else ...[
                                        Text('$commitCount commits in stack',
                                            style: const TextStyle(
                                                fontFamily: 'Inter',
                                                fontSize: 12,
                                                color: _muted)),
                                        if (commitCount > 3)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 10),
                                            child: Text(
                                              'Showing 1–$visibleCommitCount of $commitCount',
                                              style: const TextStyle(
                                                  fontFamily: 'Inter',
                                                  fontSize: 12,
                                                  color: _muted),
                                            ),
                                          ),
                                        const SizedBox(height: 18),
                                        _detail('Repository', repositoryName),
                                        _detail(
                                            'Base branch',
                                            baseBranch.isEmpty
                                                ? 'Unknown'
                                                : baseBranch),
                                        _detail(
                                            'Current branch',
                                            branch.isEmpty
                                                ? 'Unknown'
                                                : branch),
                                      ],
                                      if (!valid && state.errorMessage != null)
                                        Padding(
                                            padding:
                                                const EdgeInsets.only(top: 12),
                                            child: Text(state.errorMessage!,
                                                style: const TextStyle(
                                                    fontFamily: 'Inter',
                                                    fontSize: 12,
                                                    color: Color(0xffffb4ab)))),
                                      const Spacer(),
                                      if (commitCount > visibleCommitCount &&
                                          !state.isDirty)
                                        SizedBox(
                                          width: double.infinity,
                                          height: 38,
                                          child: FilledButton(
                                            onPressed: onLoadMore,
                                            style: FilledButton.styleFrom(
                                                backgroundColor: _accent,
                                                foregroundColor:
                                                    const Color(0xff101820)),
                                            child: Text(
                                              'View commits ${visibleCommitCount + 1}–${(visibleCommitCount + 5).clamp(1, commitCount)}',
                                              style: const TextStyle(
                                                  fontFamily: 'Inter',
                                                  fontSize: 12),
                                            ),
                                          ),
                                        ),
                                      if (commitCount <= visibleCommitCount &&
                                          !state.isDirty) ...[
                                        SizedBox(
                                          width: double.infinity,
                                          height: 38,
                                          child: OutlinedButton(
                                            onPressed:
                                                rebasing ? null : onChooseBase,
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: _text,
                                              side: const BorderSide(
                                                  color: _divider),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                            ),
                                            child: const Text(
                                                'Change base branch',
                                                style: TextStyle(
                                                    fontFamily: 'Inter',
                                                    fontSize: 12)),
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                      ],
                                      SizedBox(
                                          width: double.infinity,
                                          height: 38,
                                          child: FilledButton(
                                            onPressed: (!valid ||
                                                    rebasing ||
                                                    commitCount == 0)
                                                ? null
                                                : onPreview,
                                            style: FilledButton.styleFrom(
                                                backgroundColor: _accent,
                                                foregroundColor:
                                                    const Color(0xff101820)),
                                            child: rebasing
                                                ? const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                            strokeWidth: 2))
                                                : const Text('Preview rebase',
                                                    style: TextStyle(
                                                        fontFamily: 'Inter',
                                                        fontSize: 12)),
                                          )),
                                      if (state.isDirty)
                                        TextButton(
                                            onPressed: rebasing
                                                ? null
                                                : () => ref
                                                    .read(rebaseCanvasProvider
                                                        .notifier)
                                                    .reset(),
                                            child: const Text('Reset order')),
                                    ]),
    );
  }

  Widget _baseBranchChooser({
    required String baseBranch,
    required List<String> branchOptions,
    required ValueChanged<String> onSelectBase,
    required ValueChanged<String> onHighlightBase,
    required VoidCallback onCancel,
  }) {
    final options = branchOptions.toSet().toList()..sort();
    if (baseBranch.isNotEmpty && !options.contains(baseBranch)) {
      options.insert(0, baseBranch);
    }
    final selected = options.isEmpty
        ? ''
        : options.firstWhere(
            (option) => option == baseBranch,
            orElse: () => options.first,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Choose base branch',
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: _text)),
        const SizedBox(height: 28),
        Text(
          selected.isEmpty
              ? 'No local branches available'
              : '$selected selected',
          style:
              const TextStyle(fontFamily: 'Inter', fontSize: 12, color: _muted),
        ),
        if (options.length > 1) ...[
          const SizedBox(height: 18),
          DropdownButtonFormField<String>(
            value: selected.isEmpty ? null : selected,
            dropdownColor: _panel,
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 13, color: _text),
            decoration: InputDecoration(
              labelText: 'Base branch',
              labelStyle: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted),
              filled: true,
              fillColor: _panel,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: _divider),
              ),
            ),
            items: [
              for (final option in options)
                DropdownMenuItem(value: option, child: Text(option)),
            ],
            onChanged: (value) {
              if (value != null) onHighlightBase(value);
            },
          ),
        ],
        const Spacer(),
        SizedBox(
          width: double.infinity,
          height: 38,
          child: FilledButton(
            onPressed: selected.isEmpty ? null : () => onSelectBase(selected),
            style: FilledButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: const Color(0xff101820),
            ),
            child: Text(
              selected.isEmpty ? 'Choose a branch' : 'Use $selected as base',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Inter', fontSize: 12),
            ),
          ),
        ),
        TextButton(onPressed: onCancel, child: const Text('Cancel')),
      ],
    );
  }

  Widget _workingTreeWarning({
    required VoidCallback onBackToStack,
    required VoidCallback? onViewWorkingChanges,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Working tree has changes',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: _text)),
          const SizedBox(height: 28),
          const Text(
              'Review and commit or stash your changes, then return to rebase.',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 12, color: _muted)),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: OutlinedButton(
              onPressed: onBackToStack,
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                side: const BorderSide(color: _divider),
              ),
              child: const Text('Back to stack',
                  style: TextStyle(fontFamily: 'Inter', fontSize: 12)),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: FilledButton(
              onPressed: onViewWorkingChanges,
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: const Color(0xff101820),
              ),
              child: const Text('View working changes',
                  style: TextStyle(fontFamily: 'Inter', fontSize: 12)),
            ),
          ),
        ],
      );

  Widget _invalidBaseBranch({
    required String baseBranch,
    required VoidCallback onChooseAnother,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Invalid base branch',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: _text)),
          const SizedBox(height: 28),
          Text(
            baseBranch.isEmpty
                ? 'The target branch could not be found.'
                : 'The target branch "$baseBranch" could not be found.',
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _warning),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: FilledButton(
              onPressed: onChooseAnother,
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: const Color(0xff101820),
              ),
              child: const Text('Choose another branch',
                  style: TextStyle(fontFamily: 'Inter', fontSize: 12)),
            ),
          ),
        ],
      );

  Widget _detail(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted))),
          Flexible(
              child: Text(value,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _text))),
        ]),
      );

  Widget _selectedCommitInspector(
    AtomicCommitUnit commit,
    int index,
    String action,
    VoidCallback onChooseAction,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Commit ${index + 1} selected',
              style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: _text)),
          const SizedBox(height: 28),
          Text(commit.conventionalTitle,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: FilledButton(
              onPressed: onChooseAction,
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: const Color(0xff101820),
              ),
              child: Text(
                  action == 'pick'
                      ? 'Choose action'
                      : 'Action · ${action.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Inter', fontSize: 12)),
            ),
          ),
        ],
      );

  Widget _commitActionChooser({
    required AtomicCommitUnit commit,
    required String currentAction,
    required bool canSquash,
    required ValueChanged<String> onChoose,
    required VoidCallback onCancel,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Choose rebase action',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: _text)),
          const SizedBox(height: 28),
          Text(commit.conventionalTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
          const SizedBox(height: 18),
          _actionChoice(
            label: 'Pick',
            description: 'Keep this commit',
            selected: currentAction == 'pick',
            enabled: true,
            onTap: () => onChoose('pick'),
          ),
          const SizedBox(height: 8),
          _actionChoice(
            label: 'Squash',
            description: 'Combine with the preceding commit',
            selected: currentAction == 'squash',
            enabled: canSquash,
            onTap: () => onChoose('squash'),
          ),
          const SizedBox(height: 8),
          _actionChoice(
            label: 'Drop',
            description: 'Exclude from the rebase',
            selected: currentAction == 'drop',
            enabled: true,
            onTap: () => onChoose('drop'),
          ),
          const Spacer(),
          TextButton(onPressed: onCancel, child: const Text('Back')),
        ],
      );

  Widget _actionChoice({
    required String label,
    required String description,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) =>
      Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? const Color(0xff343b3e) : _panel,
              border: Border.all(color: selected ? _accent : _divider),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: enabled ? _text : _muted)),
                const SizedBox(height: 4),
                Text(description,
                    style: const TextStyle(
                        fontFamily: 'Inter', fontSize: 11, color: _muted)),
                if (!enabled)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('This is the first commit in the stack.',
                        style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 10,
                            color: Color(0xffffb4ab))),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _preparedPlan(
    BuildContext context,
    WidgetRef ref, {
    required String repositoryName,
    required String baseBranch,
    required List<AtomicCommitUnit> commits,
    required Map<String, String> actions,
  }) {
    final todo = _buildTodoPlan(commits, actions, baseBranch);
    return ColoredBox(
      color: const Color(0xff17191a),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 596),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Rebase plan',
                    style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: _text)),
                const SizedBox(height: 28),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xff222526),
                    border: Border.all(color: _divider),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xff2b2d2e),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text('PREPARED',
                            style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Color(0xff63d199))),
                      ),
                      const SizedBox(height: 14),
                      const Text('Review the order',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: _text)),
                      const SizedBox(height: 12),
                      _planFact('Plan', '${commits.length} ordered commits'),
                      _planFact('Base',
                          baseBranch.isEmpty ? 'Unavailable' : baseBranch),
                      const SizedBox(height: 20),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: todo));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Rebase todo plan copied.')),
                            );
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: _accent,
                            foregroundColor: const Color(0xff101820),
                          ),
                          child: const Text('Copy todo plan'),
                        ),
                        OutlinedButton(
                          onPressed: () => ref
                              .read(rebaseCanvasProvider.notifier)
                              .returnToPlan(),
                          style: OutlinedButton.styleFrom(
                              foregroundColor: _text,
                              side: const BorderSide(color: _divider)),
                          child: const Text('Back to plan'),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      const Text(
                          'Otto has not run Git. Copy this plan into your Git client, then return here to refresh rebase status.',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              height: 1.4,
                              color: _muted)),
                      if (onReviewStatus != null) ...[
                        const SizedBox(height: 20),
                        const Divider(color: _divider),
                        const SizedBox(height: 8),
                        const Text('After running Git',
                            style: TextStyle(
                                color: _text, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        const Text(
                            'Check the updated history or review recovery points in Sync & recovery.',
                            style: TextStyle(color: _muted, fontSize: 12)),
                        TextButton.icon(
                          onPressed: onReviewStatus,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Refresh rebase status'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _proposedOrder(
    BuildContext context,
    WidgetRef ref, {
    required String repositoryName,
    required String baseBranch,
    required List<AtomicCommitUnit> commits,
    required Map<String, String> actions,
  }) {
    return ColoredBox(
      color: _canvas,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Review the proposed rebase order',
                  style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: _text)),
              const SizedBox(height: 8),
              const Text('Inspect the todo plan before Otto prepares it.',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 14, color: _muted)),
              const SizedBox(height: 22),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                    color: _panel,
                    border: Border.all(color: _divider),
                    borderRadius: BorderRadius.circular(14)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                              color: const Color(0xff1f4757),
                              borderRadius: BorderRadius.circular(16)),
                          child: const Text('PLAN PREVIEW',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xff54c7f2)))),
                      const SizedBox(height: 18),
                      const Text('Proposed todo order',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: _text)),
                      const SizedBox(height: 8),
                      const Text(
                          'Otto prepares the todo plan. Git performs the rebase when you run it.',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              color: _muted)),
                      const SizedBox(height: 16),
                      for (var i = 0; i < commits.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '${actions[commits[i].id] ?? 'pick'}  #${commits[i].prNumber ?? i + 1}  ·  ${commits[i].summary}',
                            style: const TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 12,
                                color: _text),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                            'Order  ·  base branch first, dependent slices after${baseBranch.isEmpty ? '' : ' ($baseBranch)'}',
                            style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 12,
                                color: _muted)),
                      ),
                      const SizedBox(height: 22),
                      Wrap(spacing: 12, runSpacing: 8, children: [
                        FilledButton(
                          onPressed: () => ref
                              .read(rebaseCanvasProvider.notifier)
                              .prepareTodoPlan(),
                          style: FilledButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: const Color(0xff101820)),
                          child: const Text('Prepare todo plan'),
                        ),
                        OutlinedButton(
                          onPressed: () => ref
                              .read(rebaseCanvasProvider.notifier)
                              .returnToPlan(),
                          style: OutlinedButton.styleFrom(
                              foregroundColor: _text,
                              side: const BorderSide(color: _divider)),
                          child: const Text('Back to rebase plan'),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      Text(
                          '$repositoryName · ${baseBranch.isEmpty ? 'Unknown base' : baseBranch} · ${commits.length} commits',
                          style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 11,
                              color: _muted)),
                    ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _planPreparationError(BuildContext context, WidgetRef ref) {
    return ColoredBox(
      color: _canvas,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Could not prepare the todo plan',
                  style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: _text)),
              const SizedBox(height: 8),
              const Text('The Git rebase was not run.',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 14, color: _muted)),
              const SizedBox(height: 22),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                    color: _panel,
                    border: Border.all(color: _divider),
                    borderRadius: BorderRadius.circular(14)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                              color: const Color(0xff4d331c),
                              borderRadius: BorderRadius.circular(16)),
                          child: const Text('PREPARATION ERROR',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xfff5a84f)))),
                      const SizedBox(height: 18),
                      const Text('Review the plan and try again',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: _text)),
                      const SizedBox(height: 8),
                      const Text(
                          'Otto could not prepare the requested todo plan. Check the current branch and proposed order before retrying.',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              color: _muted)),
                      const SizedBox(height: 16),
                      const Text(
                          'Current repository state  ·  review before continuing',
                          style: TextStyle(
                              fontFamily: 'Inter', fontSize: 12, color: _text)),
                      const SizedBox(height: 8),
                      const Text('No Git rebase was started',
                          style: TextStyle(
                              fontFamily: 'Inter', fontSize: 12, color: _text)),
                      const SizedBox(height: 8),
                      const Text(
                          'If the branch changed, return to the rebase plan and refresh it.',
                          style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              color: _muted)),
                      const SizedBox(height: 22),
                      Wrap(spacing: 12, runSpacing: 8, children: [
                        FilledButton(
                          onPressed: () => ref
                              .read(rebaseCanvasProvider.notifier)
                              .preparePlan(),
                          style: FilledButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: const Color(0xff101820)),
                          child: const Text('Retry preparation'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            await ref
                                .read(workspaceProvider.notifier)
                                .refreshWorkspace();
                            ref.read(rebaseCanvasProvider.notifier).reset();
                          },
                          style: OutlinedButton.styleFrom(
                              foregroundColor: _text,
                              side: const BorderSide(color: _divider)),
                          child: const Text('Back to rebase plan'),
                        ),
                      ]),
                    ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _planFact(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 52,
              child: Text('$label ·',
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 11, color: _muted))),
          Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 11, color: _text))),
        ]),
      );

  String _buildTodoPlan(
    List<AtomicCommitUnit> commits,
    Map<String, String> actions,
    String baseBranch,
  ) {
    final lines = <String>[
      '# Otto rebase plan. Git has not been started.',
      '# Base: ${baseBranch.isEmpty ? 'unavailable' : baseBranch}',
    ];
    for (final commit in commits) {
      final action = actions[commit.id] ?? 'pick';
      final subject = commit.conventionalTitle.replaceAll(RegExp(r'\s+'), ' ');
      final refName = commit.branchName.isEmpty ? commit.id : commit.branchName;
      lines.add('$action $refName $subject');
    }
    return lines.join('\n');
  }

  String _friendlyError(String error) => error;
}

class _OutcomeBanner extends StatelessWidget {
  const _OutcomeBanner({
    required this.title,
    required this.message,
    required this.onDismiss,
    this.onViewDependencies,
    this.onViewConflict,
    this.onCheckResolution,
  });
  final String title;
  final String message;
  final VoidCallback onDismiss;
  final VoidCallback? onViewDependencies;
  final VoidCallback? onViewConflict;
  final VoidCallback? onCheckResolution;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        color: const Color(0xff682b2b),
        child: Row(children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                Text(title,
                    style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white)),
                if (message.isNotEmpty)
                  Text(message,
                      style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12,
                          color: Colors.white)),
              ])),
          if (onViewConflict != null)
            TextButton(
                onPressed: onViewConflict, child: const Text('View conflict')),
          if (onCheckResolution != null)
            TextButton(
                onPressed: onCheckResolution,
                child: const Text('Check resolution')),
          if (onViewDependencies != null)
            TextButton(
              onPressed: onViewDependencies,
              child: const Text('View dependencies'),
            ),
          IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 16, color: Colors.white)),
        ]),
      );
}
