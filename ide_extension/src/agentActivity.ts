export type AgentActivityStatus = 'active' | 'working' | 'saved' | 'idle';

export interface AgentActivityReporter {
  reportAgentActivity(params: {
    agentId: string;
    workspacePath: string;
    activeFiles: string[];
    status: AgentActivityStatus;
  }): Promise<{ ok: boolean }>;
}

/// Clears the last editor activity snapshot when its extension shuts down.
/// A failed report is harmless because the connection may already be offline.
export async function clearAgentActivityOnDeactivate(
  reporter: AgentActivityReporter,
  workspacePath: string | null,
  agentId = 'vscode',
): Promise<void> {
  if (!workspacePath) return;
  try {
    await reporter.reportAgentActivity({
      agentId,
      workspacePath,
      activeFiles: [],
      status: 'idle',
    });
  } catch {
    // Deactivation must finish even when the local daemon is unavailable.
  }
}
