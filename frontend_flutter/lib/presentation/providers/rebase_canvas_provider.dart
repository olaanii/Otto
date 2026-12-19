import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/atomic_commit_unit.dart';
import '../../domain/usecases/rebase_and_reorder_stack_usecase.dart';
import 'workspace_provider.dart';

final rebaseAndReorderStackUseCaseProvider =
    Provider<RebaseAndReorderStackUseCase>((ref) {
  final repo = ref.watch(gitRepositoryProvider);
  return RebaseAndReorderStackUseCase(repo);
});

class RebaseCanvasState {
  final List<String> orderedCommitIds;
  final bool isDirty;
  final bool isRebasing;
  final bool isValid;
  final String? errorMessage;
  final String baseBranch;
  final bool isChoosingBaseBranch;
  final String? selectedCommitId;
  final bool isChoosingCommitAction;
  final Map<String, String> commitActions;
  final bool isPlanPrepared;
  final bool isReviewingPlan;
  final bool isPlanPreparationFailed;
  final int visibleCommitCount;
  final String? planUpdateTitle;
  final String? planUpdateMessage;
  final String? confirmationToken;
  final DateTime? confirmationExpiresAt;

  const RebaseCanvasState({
    this.orderedCommitIds = const [],
    this.isDirty = false,
    this.isRebasing = false,
    this.isValid = true,
    this.errorMessage,
    this.baseBranch = '',
    this.isChoosingBaseBranch = false,
    this.selectedCommitId,
    this.isChoosingCommitAction = false,
    this.commitActions = const {},
    this.isPlanPrepared = false,
    this.isReviewingPlan = false,
    this.isPlanPreparationFailed = false,
    this.visibleCommitCount = 3,
    this.planUpdateTitle,
    this.planUpdateMessage,
    this.confirmationToken,
    this.confirmationExpiresAt,
  });

  RebaseCanvasState copyWith({
    List<String>? orderedCommitIds,
    bool? isDirty,
    bool? isRebasing,
    bool? isValid,
    String? errorMessage,
    String? baseBranch,
    bool? isChoosingBaseBranch,
    String? selectedCommitId,
    bool clearSelectedCommitId = false,
    bool? isChoosingCommitAction,
    Map<String, String>? commitActions,
    bool? isPlanPrepared,
    bool? isReviewingPlan,
    bool? isPlanPreparationFailed,
    int? visibleCommitCount,
    String? planUpdateTitle,
    String? planUpdateMessage,
    bool clearPlanUpdate = false,
    String? confirmationToken,
    DateTime? confirmationExpiresAt,
    bool clearConfirmation = false,
  }) {
    return RebaseCanvasState(
      orderedCommitIds: orderedCommitIds ?? this.orderedCommitIds,
      isDirty: isDirty ?? this.isDirty,
      isRebasing: isRebasing ?? this.isRebasing,
      isValid: isValid ?? this.isValid,
      errorMessage: errorMessage,
      baseBranch: baseBranch ?? this.baseBranch,
      isChoosingBaseBranch: isChoosingBaseBranch ?? this.isChoosingBaseBranch,
      selectedCommitId: clearSelectedCommitId
          ? null
          : selectedCommitId ?? this.selectedCommitId,
      isChoosingCommitAction:
          isChoosingCommitAction ?? this.isChoosingCommitAction,
      commitActions: commitActions ?? this.commitActions,
      isPlanPrepared: isPlanPrepared ?? this.isPlanPrepared,
      isReviewingPlan: isReviewingPlan ?? this.isReviewingPlan,
      isPlanPreparationFailed:
          isPlanPreparationFailed ?? this.isPlanPreparationFailed,
      visibleCommitCount: visibleCommitCount ?? this.visibleCommitCount,
      planUpdateTitle:
          clearPlanUpdate ? null : planUpdateTitle ?? this.planUpdateTitle,
      planUpdateMessage:
          clearPlanUpdate ? null : planUpdateMessage ?? this.planUpdateMessage,
      confirmationToken: clearConfirmation
          ? null
          : confirmationToken ?? this.confirmationToken,
      confirmationExpiresAt: clearConfirmation
          ? null
          : confirmationExpiresAt ?? this.confirmationExpiresAt,
    );
  }
}

class RebaseCanvasNotifier extends StateNotifier<RebaseCanvasState> {
  final RebaseAndReorderStackUseCase _rebaseUseCase;
  final Ref _ref;

  RebaseCanvasNotifier({
    required RebaseAndReorderStackUseCase rebaseUseCase,
    required Ref ref,
  })  : _rebaseUseCase = rebaseUseCase,
        _ref = ref,
        super(const RebaseCanvasState()) {
    _syncWithWorkspace();
  }

  void _syncWithWorkspace() {
    final workspace = _ref.read(workspaceProvider);
    final ids = workspace.stackGraph.commits.map((c) => c.id).toList();
    final branch = workspace.verifiedBranch.isNotEmpty
        ? workspace.verifiedBranch
        : workspace.currentBranch;
    state = state.copyWith(
      orderedCommitIds: ids,
      isDirty: false,
      isValid: true,
      baseBranch: branch,
      isChoosingBaseBranch: false,
      clearSelectedCommitId: true,
      isChoosingCommitAction: false,
      commitActions: const {},
      isPlanPrepared: false,
      clearConfirmation: true,
      isReviewingPlan: false,
      isPlanPreparationFailed: false,
      visibleCommitCount: ids.length > 3 ? 3 : ids.length,
      clearPlanUpdate: true,
    );
  }

  void showNextCommitPage() {
    if (state.visibleCommitCount >= state.orderedCommitIds.length) return;
    state = state.copyWith(
      visibleCommitCount: (state.visibleCommitCount + 5)
          .clamp(0, state.orderedCommitIds.length)
          .toInt(),
    );
  }

  void showBaseBranchChooser() =>
      state = state.copyWith(isChoosingBaseBranch: true, errorMessage: null);

  void selectBaseBranch(String branch) {
    state = state.copyWith(
      baseBranch: branch,
      isChoosingBaseBranch: false,
      isPlanPrepared: false,
      clearConfirmation: true,
      isReviewingPlan: false,
      isPlanPreparationFailed: false,
      errorMessage: null,
    );
  }

  void highlightBaseBranch(String branch) {
    state = state.copyWith(baseBranch: branch, errorMessage: null);
  }

  void closeBaseBranchChooser() =>
      state = state.copyWith(isChoosingBaseBranch: false);

  void selectCommit(String commitId) {
    state = state.copyWith(
      selectedCommitId: commitId,
      isChoosingCommitAction: false,
      isChoosingBaseBranch: false,
      isPlanPrepared: false,
      clearConfirmation: true,
      isReviewingPlan: false,
      isPlanPreparationFailed: false,
      errorMessage: null,
    );
  }

  void clearSelectedCommit() => state = state.copyWith(
        clearSelectedCommitId: true,
        isChoosingCommitAction: false,
      );

  void showCommitActionChooser() =>
      state = state.copyWith(isChoosingCommitAction: true);

  void closeCommitActionChooser() =>
      state = state.copyWith(isChoosingCommitAction: false);

  void setCommitAction(String commitId, String action) {
    final index = state.orderedCommitIds.indexOf(commitId);
    if (action == 'squash' && index <= 0) {
      state = state.copyWith(
        isChoosingCommitAction: false,
        errorMessage:
            'The first commit cannot be squashed; it has no preceding commit.',
      );
      return;
    }
    final updated = Map<String, String>.from(state.commitActions);
    if (action == 'pick') {
      updated.remove(commitId);
    } else {
      updated[commitId] = action;
    }
    if (state.orderedCommitIds.every((id) => updated[id] == 'drop')) {
      state = state.copyWith(
        commitActions: updated,
        isChoosingCommitAction: false,
        isDirty: true,
        isValid: false,
        isPlanPrepared: false,
        clearConfirmation: true,
        errorMessage: 'A rebase plan must keep at least one commit.',
      );
      return;
    }
    state = state.copyWith(
      commitActions: updated,
      isChoosingCommitAction: false,
      clearSelectedCommitId: true,
      isDirty: true,
      isValid: true,
      isPlanPrepared: false,
      clearConfirmation: true,
      planUpdateTitle: 'Commit action changed',
      planUpdateMessage:
          '${action.toUpperCase()} selected for commit ${index + 1}',
      errorMessage: null,
    );
  }

  void preparePlan() {
    if (!state.isValid || state.orderedCommitIds.isEmpty) {
      state = state.copyWith(
        isPlanPreparationFailed: true,
        errorMessage:
            state.errorMessage ?? 'Review the rebase plan before continuing.',
      );
      return;
    }
    state = state.copyWith(
      isPlanPrepared: false,
      clearConfirmation: true,
      isReviewingPlan: true,
      isPlanPreparationFailed: false,
      errorMessage: null,
    );
  }

  Future<void> prepareTodoPlan() async {
    if (!state.isValid || state.orderedCommitIds.isEmpty) {
      state = state.copyWith(
        isReviewingPlan: false,
        isPlanPreparationFailed: true,
        errorMessage:
            state.errorMessage ?? 'Review the rebase plan before continuing.',
      );
      return;
    }
    state = state.copyWith(isRebasing: true, errorMessage: null);
    try {
      final workspace = _ref.read(workspaceProvider);
      final preview = await _rebaseUseCase.preview(
        currentGraph: workspace.stackGraph,
        proposedCommitOrder: state.orderedCommitIds,
        baseBranch: state.baseBranch,
      );
      final token = preview['confirmation_token'];
      final expires = DateTime.tryParse(
          preview['confirmation_expires_at']?.toString() ?? '');
      if (token is! String || token.trim().isEmpty || expires == null) {
        throw StateError('The daemon did not prepare a valid rebase approval.');
      }
      state = state.copyWith(
        isRebasing: false,
        isReviewingPlan: false,
        isPlanPrepared: true,
        isPlanPreparationFailed: false,
        confirmationToken: token,
        confirmationExpiresAt: expires,
        errorMessage: null,
      );
    } catch (e) {
      state = state.copyWith(
        isRebasing: false,
        isReviewingPlan: false,
        isPlanPrepared: false,
        isPlanPreparationFailed: true,
        clearConfirmation: true,
        errorMessage: e.toString(),
      );
    }
  }

  void returnToPlan() {
    state = state.copyWith(
      isPlanPrepared: false,
      clearConfirmation: true,
      isReviewingPlan: false,
      isPlanPreparationFailed: false,
    );
  }

  void reorderCommit(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;

    final updated = List<String>.from(state.orderedCommitIds);
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final item = updated.removeAt(oldIndex);
    updated.insert(newIndex, item);

    final workspace = _ref.read(workspaceProvider);
    final isValid = workspace.stackGraph.isValidOrder(updated);
    if (!isValid) {
      final indexById = <String, int>{
        for (var index = 0; index < updated.length; index++)
          updated[index]: index,
      };
      AtomicCommitUnit? offender;
      AtomicCommitUnit? offenderParent;
      for (final commit in workspace.stackGraph.commits) {
        if (commit.parentCommitId == null) continue;
        AtomicCommitUnit? parent;
        for (final candidate in workspace.stackGraph.commits) {
          if (candidate.id == commit.parentCommitId ||
              candidate.branchName == commit.parentCommitId) {
            parent = candidate;
            break;
          }
        }
        if (parent == null) continue;
        final parentIndex = indexById[parent.id];
        final childIndex = indexById[commit.id];
        if (parentIndex != null &&
            childIndex != null &&
            parentIndex >= childIndex) {
          offender = commit;
          offenderParent = parent;
          break;
        }
      }
      final parentName = offenderParent?.summary ?? 'its dependency';
      final message = offender == null
          ? 'This slice cannot move above its dependency. No stack order was changed.'
          : '${offender.summary} depends on $parentName. No stack order was changed.';
      state = state.copyWith(
        planUpdateTitle: 'Order unchanged',
        planUpdateMessage: message,
        errorMessage: message,
        clearConfirmation: true,
      );
      return;
    }
    final firstSquash =
        updated.isNotEmpty && state.commitActions[updated.first] == 'squash';
    final keepsACommit = updated.any((id) => state.commitActions[id] != 'drop');
    final validPlan = isValid && !firstSquash && keepsACommit;

    state = state.copyWith(
      orderedCommitIds: updated,
      isDirty: true,
      isValid: validPlan,
      isPlanPrepared: false,
      clearConfirmation: true,
      planUpdateTitle: 'Commit order changed',
      planUpdateMessage: newIndex < oldIndex
          ? 'Moved commit ${oldIndex + 1} above commit ${newIndex + 1}'
          : 'Moved commit ${oldIndex + 1} below commit ${newIndex + 1}',
      errorMessage: firstSquash
          ? 'The first commit cannot be squashed; it has no preceding commit.'
          : keepsACommit
              ? null
              : 'A rebase plan must keep at least one commit.',
    );
  }

  Future<bool> executeRebase() async {
    if (!state.isValid) return false;

    state = state.copyWith(isRebasing: true, errorMessage: null);
    try {
      final workspace = _ref.read(workspaceProvider);
      final token = state.confirmationToken;
      if (token == null ||
          token.isEmpty ||
          state.confirmationExpiresAt?.isAfter(DateTime.now()) != true) {
        throw StateError('Rebase approval expired. Preview the plan again.');
      }
      await _rebaseUseCase(
        currentGraph: workspace.stackGraph,
        proposedCommitOrder: state.orderedCommitIds,
        confirmationToken: token,
        baseBranch: state.baseBranch,
      );

      await _ref.read(workspaceProvider.notifier).refreshWorkspace();
      state = state.copyWith(
        isRebasing: false,
        isDirty: false,
        isPlanPrepared: false,
        clearConfirmation: true,
        planUpdateTitle: 'Local rebase result refreshed',
        planUpdateMessage:
            'Local Git updated the branch. Refresh the stack and rerun affected checks.',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isRebasing: false,
        isPlanPrepared: false,
        clearConfirmation: true,
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  void reset() {
    _syncWithWorkspace();
  }
}

final rebaseCanvasProvider =
    StateNotifierProvider<RebaseCanvasNotifier, RebaseCanvasState>((ref) {
  final useCase = ref.watch(rebaseAndReorderStackUseCaseProvider);
  return RebaseCanvasNotifier(rebaseUseCase: useCase, ref: ref);
});
