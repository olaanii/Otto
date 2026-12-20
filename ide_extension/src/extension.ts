import * as vscode from 'vscode';
import * as path from 'path';
import { OttoDaemonClient } from './daemonClient';
import { clearAgentActivityOnDeactivate } from './agentActivity';
import { OttoStatusBar } from './statusBar';
import { OttoHudPanel } from './hudPanel';
import { DaemonEvent, WorkspaceState } from './types';

let daemonClient: OttoDaemonClient;
let statusBar: OttoStatusBar;
let sseUnsubscribe: (() => void) | null = null;
let pollTimer: NodeJS.Timeout | null = null;
let activityTimer: NodeJS.Timeout | null = null;
let lastActivityWorkspacePath: string | null = null;

function scheduleAgentActivity(document?: vscode.TextDocument, status: 'active' | 'working' | 'saved' = 'active') {
  if (activityTimer) clearTimeout(activityTimer);
  const activeDocument = document ?? vscode.window.activeTextEditor?.document;
  const workspace = activeDocument?.uri.scheme === 'file'
    ? vscode.workspace.getWorkspaceFolder(activeDocument.uri)
    : undefined;
  const workspacePath = workspace?.uri.fsPath
    ?? lastActivityWorkspacePath
    ?? vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
  if (!workspacePath) return;

  let activeFiles: string[] = [];
  if (activeDocument?.uri.scheme === 'file' && workspace) {
    const relativeFile = path.relative(workspace.uri.fsPath, activeDocument.uri.fsPath);
    const segments = relativeFile.split(/[\\/]/);
    const isWorkspaceRelative = relativeFile.length > 0
      && !path.isAbsolute(relativeFile)
      && relativeFile !== '..'
      && !relativeFile.startsWith(`..${path.sep}`)
      && !segments.some((part) => ['.git', 'node_modules', '.data'].includes(part.toLowerCase()));
    if (isWorkspaceRelative) {
      activeFiles = [relativeFile.split(path.sep).join('/')];
    }
  }

  activityTimer = setTimeout(() => {
    activityTimer = null;
    const previousWorkspace = lastActivityWorkspacePath;
    lastActivityWorkspacePath = workspacePath;
    if (previousWorkspace && previousWorkspace.toLowerCase() !== workspacePath.toLowerCase()) {
      void daemonClient.reportAgentActivity({
        agentId: 'vscode',
        workspacePath: previousWorkspace,
        activeFiles: [],
        status: 'active',
      }).catch(() => {
        // A workspace that is no longer authorized has no activity feed.
      });
    }
    void daemonClient.reportAgentActivity({
      agentId: 'vscode',
      workspacePath,
      activeFiles,
      status: activeFiles.length > 0 ? status : 'active',
    }).catch(() => {
      // A workspace that is not currently authorized has no activity feed.
    });
  }, 350);
}

function clearReportedAgentActivity() {
  if (activityTimer) clearTimeout(activityTimer);
  const workspacePath = lastActivityWorkspacePath;
  if (!workspacePath) return;

  activityTimer = setTimeout(() => {
    activityTimer = null;
    void daemonClient.reportAgentActivity({
      agentId: 'vscode',
      workspacePath,
      activeFiles: [],
      status: 'idle',
    }).catch(() => {
      // A workspace that is no longer authorized has no activity feed.
    });
  }, 100);
}

export function activate(context: vscode.ExtensionContext) {
  daemonClient = new OttoDaemonClient();
  statusBar = new OttoStatusBar();

  // Register command: Open HUD
  const openHudCmd = vscode.commands.registerCommand('otto.openHUD', () => {
    OttoHudPanel.createOrShow(context.extensionUri, daemonClient);
  });

  // Register command: Slice & Commit
  const sliceAndCommitCmd = vscode.commands.registerCommand('otto.sliceAndCommit', async () => {
    try {
      statusBar.showSyncing('Slicing & committing...');
      const res = await daemonClient.pushStack({ pushAll: true });
      vscode.window.showInformationMessage(
        `Otto: Pushed ${res.pushedCount} atomic commit(s) (PR #${res.latestPrNumber}) to GitHub!`
      );
      await refreshState();
    } catch (err: any) {
      vscode.window.showErrorMessage(`Otto slice & commit failed: ${err.message}`);
      await refreshState();
    }
  });

  // Register command: Sync Now
  const syncNowCmd = vscode.commands.registerCommand('otto.syncNow', async () => {
    try {
      statusBar.showSyncing('Syncing GitHub stack...');
      await daemonClient.syncNow();
      vscode.window.showInformationMessage('Otto: Stacked PRs successfully synced with GitHub.');
      await refreshState();
    } catch (err: any) {
      vscode.window.showErrorMessage(`Otto sync failed: ${err.message}`);
      await refreshState();
    }
  });

  // Register command: Toggle Daemon
  const toggleDaemonCmd = vscode.commands.registerCommand('otto.toggleDaemon', async () => {
    try {
      const res = await daemonClient.toggleDaemon();
      const statusText = res.daemonActive ? 'ACTIVE' : 'PAUSED';
      vscode.window.showInformationMessage(`Otto background daemon is now ${statusText}.`);
      await refreshState();
    } catch (err: any) {
      vscode.window.showErrorMessage(`Otto toggle daemon failed: ${err.message}`);
    }
  });

  context.subscriptions.push(
    openHudCmd,
    sliceAndCommitCmd,
    syncNowCmd,
    toggleDaemonCmd,
    statusBar
  );

  // Auto-Pilot on file save
  context.subscriptions.push(
    vscode.workspace.onDidSaveTextDocument(async (document) => {
      scheduleAgentActivity(document, 'saved');
      const config = vscode.workspace.getConfiguration('otto');
      const isAutoPilot = config.get<boolean>('autoPilot', false);
      if (!isAutoPilot) return;

      // Avoid triggering on git internals or output files
      const fsPath = document.uri.fsPath;
      if (fsPath.includes('.git') || fsPath.includes('node_modules') || fsPath.includes('.data')) {
        return;
      }

      try {
        await daemonClient.analyzeDiff({
          filePath: vscode.workspace.asRelativePath(document.uri),
        });
        await refreshState();
      } catch {
        // Silently continue if daemon is busy
      }
    })
  );

  context.subscriptions.push(
    vscode.workspace.onDidChangeTextDocument((event) => {
      if (event.contentChanges.length === 0) return;
      scheduleAgentActivity(event.document, 'working');
    })
  );

  context.subscriptions.push(
    vscode.window.onDidChangeActiveTextEditor((editor) => {
      scheduleAgentActivity(editor?.document, 'active');
    }),
    vscode.window.onDidChangeWindowState((state) => {
      if (state.focused) {
        scheduleAgentActivity(undefined, 'active');
      } else {
        clearReportedAgentActivity();
      }
    }),
  );

  // Configuration changes listener
  context.subscriptions.push(
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (e.affectsConfiguration('otto')) {
        daemonClient.refreshConfig();
        if (e.affectsConfiguration('otto.daemonUrl') || e.affectsConfiguration('otto.clerkToken')) {
          setupEventSubscription();
        }
        refreshState();
      }
    })
  );

  // Setup SSE stream subscription
  setupEventSubscription();

  // Initial fetch and regular poll interval (every 10 seconds fallback)
  scheduleAgentActivity();
  refreshState();
  pollTimer = setInterval(refreshState, 10000);
}

async function refreshState() {
  try {
    const isHealthy = await daemonClient.isHealthy();
    if (!isHealthy) {
      statusBar.update([], 0, false, false);
      return;
    }

    const state: WorkspaceState = await daemonClient.getState();
    const uncommittedLoc = (state.workingTreeHunks || []).reduce(
      (sum, h) => sum + (h.additions || 0) + (h.deletions || 0),
      0
    );

    const config = vscode.workspace.getConfiguration('otto');
    const clerkToken = config.get<string>('clerkToken', '');
    const userEmail = clerkToken ? 'authenticated-user@clerk' : undefined;

    statusBar.update(
      state.stagedAtomicStack || [],
      uncommittedLoc,
      state.daemonActive ?? true,
      true,
      userEmail
    );

    if (OttoHudPanel.currentPanel) {
      OttoHudPanel.currentPanel.refresh();
    }
  } catch {
    statusBar.update([], 0, false, false);
  }
}

function setupEventSubscription() {
  if (sseUnsubscribe) {
    sseUnsubscribe();
    sseUnsubscribe = null;
  }

  try {
    sseUnsubscribe = daemonClient.subscribeEvents(
      (event: DaemonEvent) => {
        if (event.type === 'state_updated' || event.type === 'slice_staged' || event.type === 'stack_pushed') {
          refreshState();
        }
      },
      () => {
        // Fallback polling will handle intermittent disconnections
      }
    );
  } catch {
    // Fallback polling handles offline mode
  }
}

export async function deactivate() {
  if (sseUnsubscribe) {
    sseUnsubscribe();
    sseUnsubscribe = null;
  }
  if (pollTimer) {
    clearInterval(pollTimer);
    pollTimer = null;
  }
  if (activityTimer) {
    clearTimeout(activityTimer);
    activityTimer = null;
  }
  const workspacePath = lastActivityWorkspacePath;
  lastActivityWorkspacePath = null;
  if (workspacePath && daemonClient) {
    await clearAgentActivityOnDeactivate(daemonClient, workspacePath);
  }
  if (statusBar) {
    statusBar.dispose();
  }
}
