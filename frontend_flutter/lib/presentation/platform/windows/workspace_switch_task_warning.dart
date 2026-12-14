import '../../providers/llm_selector_provider.dart';
import '../../providers/workspace_provider.dart';

/// Returns a caution when Otto or a connected agent reports unfinished work.
/// A connected IDE alone is not treated as a running task.
String? workspaceSwitchTaskWarning(
  WorkspaceState workspace,
  LlmSelectorState llm,
) {
  if (llm.isRefining) {
    return 'Otto is still analyzing the current workspace. Review the active task before switching.';
  }

  const activeRunStatuses = {
    'running',
    'working',
    'busy',
    'executing',
    'in_progress',
    'awaiting_confirmation',
  };
  final hasReportedRun = workspace.activeAgents.any((agent) {
    final status = agent.status.trim().toLowerCase().replaceAll(' ', '_');
    return activeRunStatuses.contains(status) ||
        (agent.isActive &&
            agent.currentPrompt?.trim().isNotEmpty == true &&
            status != 'idle' &&
            status != 'watching_realtime');
  });
  if (!hasReportedRun) return null;

  return 'A connected agent reports unfinished work in this workspace. Review its task before switching.';
}
