import '../models/stack_dependency_graph.dart';
import '../repositories/i_git_repository.dart';
import '../../core/errors/failure.dart';

class RebaseAndReorderStackUseCase {
  final IGitRepository gitRepository;

  RebaseAndReorderStackUseCase(this.gitRepository);

  Future<Map<String, dynamic>> preview({
    required StackDependencyGraph currentGraph,
    required List<String> proposedCommitOrder,
    String? baseBranch,
  }) async {
    if (!currentGraph.isValidOrder(proposedCommitOrder)) {
      throw const GitConflictFailure(
        'Invalid reorder: Child commits cannot precede their parents in the stack.',
      );
    }
    return gitRepository.previewRebase(
      proposedCommitOrder,
      baseBranch: baseBranch,
    );
  }

  Future<StackDependencyGraph> call({
    required StackDependencyGraph currentGraph,
    required List<String> proposedCommitOrder,
    required String confirmationToken,
    String? baseBranch,
  }) async {
    // Validate order against DAG rules
    if (!currentGraph.isValidOrder(proposedCommitOrder)) {
      throw const GitConflictFailure(
        'Invalid reorder: Child commits cannot precede their parents in the stack.',
      );
    }

    if (confirmationToken.trim().isEmpty) {
      throw const GitConflictFailure(
        'Preview and confirm the exact rebase plan before execution.',
      );
    }
    return gitRepository.rebaseAndReorderStack(
      proposedCommitOrder,
      confirmationToken: confirmationToken,
      baseBranch: baseBranch,
    );
  }
}
