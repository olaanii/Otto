import type * as vscode from 'vscode';
import * as crypto from 'crypto';
import { AtomicCommitUnit, DiffHunk, WorkspaceState } from './types';
import { OttoDaemonClient } from './daemonClient';

function getVscode(): typeof vscode {
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  return require('vscode') as typeof vscode;
}

export function generateCspNonce(): string {
  return crypto.randomBytes(16).toString('hex');
}

export function escapeHtml(value: unknown): string {
  if (value === null || value === undefined) {
    return '';
  }
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function normalizeSelectedHunkIds(selectedHunkIds: unknown): string[] | undefined {
  if (!Array.isArray(selectedHunkIds)) {
    return undefined;
  }
  const seen = new Set<string>();
  const normalized: string[] = [];
  for (const item of selectedHunkIds) {
    if (typeof item === 'string') {
      const trimmed = item.trim();
      if (trimmed && !seen.has(trimmed)) {
        seen.add(trimmed);
        normalized.push(trimmed);
      }
    }
  }
  return normalized;
}

export function filterSelectedHunks(
  hunks: readonly DiffHunk[],
  selectedHunkIds?: readonly string[]
): DiffHunk[] {
  if (!selectedHunkIds) {
    return [...hunks];
  }
  const allowed = new Set(
    selectedHunkIds
      .filter((id): id is string => typeof id === 'string')
      .map((id) => id.trim())
      .filter(Boolean)
  );
  return hunks.filter((h) => allowed.has(h.id));
}

export class OttoHudPanel {
  public static currentPanel: OttoHudPanel | undefined;
  private readonly panel: vscode.WebviewPanel;
  private readonly extensionUri: vscode.Uri;
  private readonly daemonClient: OttoDaemonClient;
  private disposables: vscode.Disposable[] = [];

  public static createOrShow(extensionUri: vscode.Uri, daemonClient: OttoDaemonClient): OttoHudPanel {
    const vs = getVscode();
    const column = vs.window.activeTextEditor
      ? vs.window.activeTextEditor.viewColumn
      : undefined;

    if (OttoHudPanel.currentPanel) {
      OttoHudPanel.currentPanel.panel.reveal(column || vs.ViewColumn.Beside);
      OttoHudPanel.currentPanel.refresh();
      return OttoHudPanel.currentPanel;
    }

    const panel = vs.window.createWebviewPanel(
      'ottoHud',
      'Otto Atomic Slicer HUD',
      column || vs.ViewColumn.Beside,
      {
        enableScripts: true,
        retainContextWhenHidden: true,
        localResourceRoots: [extensionUri],
      }
    );

    OttoHudPanel.currentPanel = new OttoHudPanel(panel, extensionUri, daemonClient);
    return OttoHudPanel.currentPanel;
  }

  private constructor(
    panel: vscode.WebviewPanel,
    extensionUri: vscode.Uri,
    daemonClient: OttoDaemonClient
  ) {
    const vs = getVscode();
    this.panel = panel;
    this.extensionUri = extensionUri;
    this.daemonClient = daemonClient;

    this.updateWebviewContent();

    this.panel.onDidDispose(() => this.dispose(), null, this.disposables);

    this.panel.webview.onDidReceiveMessage(
      async (message) => {
        if (!message || typeof message !== 'object') {
          return;
        }
        switch (message.command) {
          case 'refresh':
            await this.refresh();
            break;

          case 'commitAndPush':
            await this.handleCommitAndPush(
              typeof message.commitId === 'string' ? message.commitId : undefined,
              normalizeSelectedHunkIds(message.selectedHunkIds)
            );
            break;

          case 'refineAi':
            await this.handleRefineAi();
            break;

          case 'syncNow':
            await this.handleSyncNow();
            break;

          case 'toggleDaemon':
            await this.handleToggleDaemon();
            break;

          case 'openSettings':
            vs.commands.executeCommand('workbench.action.openSettings', 'otto');
            break;
        }
      },
      null,
      this.disposables
    );

    // Initial data load
    this.refresh();
  }

  public async refresh(): Promise<void> {
    try {
      const vs = getVscode();
      const state = await this.daemonClient.getState();
      const config = vs.workspace.getConfiguration('otto');
      const hasClerkSession = Boolean(config.get<string>('clerkToken', '').trim());
      const daemonUrl = this.daemonClient.getBaseUrl();

      this.panel.webview.postMessage({
        command: 'setState',
        state,
        daemonUrl,
        hasClerkSession,
        isHealthy: true,
      });
    } catch (err: any) {
      this.panel.webview.postMessage({
        command: 'setError',
        message: err?.message || 'Cannot reach Otto Go daemon',
        isHealthy: false,
      });
    }
  }

  private async handleCommitAndPush(commitId?: string, selectedHunkIds?: string[]): Promise<void> {
    const vs = getVscode();
    if (selectedHunkIds !== undefined && selectedHunkIds.length === 0) {
      vs.window.showWarningMessage('Otto: Select at least one diff hunk to commit and push.');
      return;
    }

    try {
      vs.window.showInformationMessage('Otto: Committing & pushing atomic stack to GitHub...');
      const res = await this.daemonClient.pushStack({
        commitIds: commitId ? [commitId] : undefined,
        selectedHunkIds,
        pushAll: !commitId,
      });
      vs.window.showInformationMessage(
        `Otto: Successfully pushed ${res.pushedCount} atomic PR${res.pushedCount === 1 ? '' : 's'} (PR #${res.latestPrNumber})!`
      );
      await this.refresh();
      vs.commands.executeCommand('otto.syncNow');
    } catch (err: any) {
      vs.window.showErrorMessage(`Otto push failed: ${err?.message || err}`);
    }
  }

  private async handleRefineAi(): Promise<void> {
    const vs = getVscode();
    try {
      vs.window.showInformationMessage('Otto: Refining Conventional Commit headers with Gemini...');
      const state = await this.daemonClient.getState();
      await this.daemonClient.refineStack(state.workingTreeHunks, state.policy);
      vs.window.showInformationMessage('Otto: Commit headers refined to Conventional Commits standards.');
      await this.refresh();
    } catch (err: any) {
      vs.window.showErrorMessage(`Otto AI refinement failed: ${err?.message || err}`);
    }
  }

  private async handleSyncNow(): Promise<void> {
    const vs = getVscode();
    try {
      await this.daemonClient.syncNow();
      vs.window.showInformationMessage('Otto: GitHub stack synchronization complete.');
      await this.refresh();
    } catch (err: any) {
      vs.window.showErrorMessage(`Otto sync failed: ${err?.message || err}`);
    }
  }

  private async handleToggleDaemon(): Promise<void> {
    const vs = getVscode();
    try {
      const res = await this.daemonClient.toggleDaemon();
      vs.window.showInformationMessage(
        `Otto Auto-Pilot Daemon is now ${res.daemonActive ? 'ACTIVE (zero-click slicing)' : 'PAUSED'}.`
      );
      await this.refresh();
    } catch (err: any) {
      vs.window.showErrorMessage(`Otto toggle failed: ${err?.message || err}`);
    }
  }

  public dispose(): void {
    OttoHudPanel.currentPanel = undefined;
    this.panel.dispose();
    while (this.disposables.length) {
      const x = this.disposables.pop();
      if (x) {
        x.dispose();
      }
    }
  }

  private updateWebviewContent(): void {
    this.panel.webview.html = this.getHtmlForWebview();
  }

  private getHtmlForWebview(): string {
    const nonce = generateCspNonce();
    return /* html */ `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; connect-src http://127.0.0.1:* http://localhost:*;">
  <title>Otto Atomic Slicer HUD</title>
  <style>
    :root {
      --bg: var(--vscode-editor-background, #121214);
      --card-bg: var(--vscode-sideBar-background, #18181b);
      --card-border: var(--vscode-widget-border, rgba(255, 255, 255, 0.08));
      --text: var(--vscode-editor-foreground, #f4f4f5);
      --text-muted: var(--vscode-descriptionForeground, #a1a1aa);
      --accent: #6366f1;
      --accent-hover: #4f46e5;
      --success: #10b981;
      --warning: #f59e0b;
      --danger: #ef4444;
      --font-mono: var(--vscode-editor-font-family, ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace);
    }

    * {
      box-sizing: border-box;
      margin: 0;
      padding: 0;
    }

    body {
      background-color: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      padding: 16px;
      font-size: 13px;
      line-height: 1.5;
    }

    /* Top Glassmorphic Navigation */
    .hud-header {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding-bottom: 14px;
      border-bottom: 1px solid var(--card-border);
      margin-bottom: 16px;
    }

    .brand-section {
      display: flex;
      align-items: center;
      gap: 10px;
    }

    .logo-badge {
      width: 28px;
      height: 28px;
      background: linear-gradient(135deg, #6366f1, #a855f7);
      border-radius: 8px;
      display: flex;
      align-items: center;
      justify-content: center;
      color: white;
      font-weight: 700;
      font-size: 15px;
      box-shadow: 0 2px 8px rgba(99, 102, 241, 0.3);
    }

    .brand-title {
      font-size: 15px;
      font-weight: 600;
      letter-spacing: -0.02em;
    }

    .brand-subtitle {
      font-size: 11px;
      color: var(--text-muted);
    }

    .header-actions {
      display: flex;
      align-items: center;
      gap: 8px;
    }

    .badge-pill {
      display: inline-flex;
      align-items: center;
      gap: 5px;
      padding: 3px 8px;
      border-radius: 9999px;
      font-size: 11px;
      font-weight: 500;
      background: rgba(255, 255, 255, 0.05);
      border: 1px solid var(--card-border);
    }

    .badge-pill.active {
      color: var(--success);
      border-color: rgba(16, 185, 129, 0.3);
      background: rgba(16, 185, 129, 0.08);
    }

    .badge-pill.paused {
      color: var(--warning);
      border-color: rgba(245, 158, 11, 0.3);
      background: rgba(245, 158, 11, 0.08);
    }

    /* Buttons */
    button {
      cursor: pointer;
      border: none;
      border-radius: 6px;
      padding: 6px 12px;
      font-size: 12px;
      font-weight: 500;
      transition: all 0.15s ease;
      display: inline-flex;
      align-items: center;
      gap: 6px;
    }

    button:disabled {
      opacity: 0.45;
      cursor: not-allowed;
    }

    .btn-primary {
      background: var(--accent);
      color: white;
    }

    .btn-primary:hover:not(:disabled) {
      background: var(--accent-hover);
      box-shadow: 0 2px 8px rgba(99, 102, 241, 0.3);
    }

    .btn-secondary {
      background: rgba(255, 255, 255, 0.08);
      color: var(--text);
      border: 1px solid var(--card-border);
    }

    .btn-secondary:hover:not(:disabled) {
      background: rgba(255, 255, 255, 0.14);
    }

    .btn-sm {
      padding: 3px 8px;
      font-size: 11px;
    }

    /* Section Cards */
    .section-card {
      background: var(--card-bg);
      border: 1px solid var(--card-border);
      border-radius: 10px;
      padding: 14px;
      margin-bottom: 14px;
      box-shadow: 0 4px 12px rgba(0, 0, 0, 0.15);
    }

    .section-title-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      margin-bottom: 10px;
    }

    .section-title {
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: 0.08em;
      color: var(--text-muted);
      font-weight: 600;
    }

    /* Candidate Commit Header Block */
    .commit-header-block {
      background: rgba(0, 0, 0, 0.2);
      border: 1px solid var(--card-border);
      border-radius: 8px;
      padding: 10px 12px;
      margin-bottom: 12px;
    }

    .commit-type-badge {
      display: inline-block;
      font-family: var(--font-mono);
      font-size: 11px;
      font-weight: 600;
      padding: 2px 6px;
      border-radius: 4px;
      margin-right: 6px;
    }

    .type-feat { background: #3b82f6; color: white; }
    .type-fix { background: #ef4444; color: white; }
    .type-refactor { background: #8b5cf6; color: white; }
    .type-test { background: #10b981; color: white; }
    .type-docs { background: #f59e0b; color: white; }
    .type-chore { background: #6b7280; color: white; }
    .type-perf { background: #0ea5e9; color: white; }

    .commit-input {
      width: 100%;
      background: transparent;
      border: none;
      color: var(--text);
      font-size: 13px;
      font-weight: 600;
      margin-top: 6px;
      padding: 4px 0;
      font-family: inherit;
    }

    .commit-input:focus {
      outline: none;
      border-bottom: 1px solid var(--accent);
    }

    .compliance-meter {
      display: flex;
      align-items: center;
      justify-content: space-between;
      margin-top: 8px;
      padding-top: 8px;
      border-top: 1px solid var(--card-border);
      font-size: 11px;
      color: var(--text-muted);
    }

    .score-badge {
      color: var(--success);
      font-weight: 600;
    }

    /* Diff Hunks List */
    .hunk-item {
      background: rgba(255, 255, 255, 0.03);
      border: 1px solid var(--card-border);
      border-radius: 6px;
      padding: 8px 10px;
      margin-bottom: 8px;
      transition: background 0.15s ease;
    }

    .hunk-item:hover {
      background: rgba(255, 255, 255, 0.05);
    }

    .hunk-header {
      display: flex;
      align-items: center;
      justify-content: space-between;
      margin-bottom: 6px;
    }

    .hunk-file {
      font-family: var(--font-mono);
      font-size: 11px;
      font-weight: 500;
      color: var(--accent);
    }

    .hunk-stats {
      font-size: 11px;
      font-family: var(--font-mono);
    }

    .stat-add { color: var(--success); }
    .stat-del { color: var(--danger); }

    .hunk-snippet {
      background: rgba(0, 0, 0, 0.35);
      border-radius: 4px;
      padding: 6px 8px;
      font-family: var(--font-mono);
      font-size: 11px;
      overflow-x: auto;
      white-space: pre;
      color: #e4e4e7;
    }

    /* Stack Queue */
    .stack-queue-list {
      display: flex;
      flex-direction: column;
      gap: 6px;
    }

    .stack-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 6px 8px;
      border-radius: 6px;
      background: rgba(255, 255, 255, 0.02);
      font-size: 12px;
    }

    /* Clerk Auth Info */
    .clerk-info {
      display: flex;
      align-items: center;
      justify-content: space-between;
      font-size: 11px;
      color: var(--text-muted);
      padding: 8px;
      border-radius: 6px;
      background: rgba(99, 102, 241, 0.05);
      border: 1px solid rgba(99, 102, 241, 0.15);
      margin-top: 12px;
    }

    .empty-state {
      text-align: center;
      padding: 24px 12px;
      color: var(--text-muted);
    }
  </style>
</head>
<body>
  <div class="hud-header">
    <div class="brand-section">
      <div class="logo-badge">🐙</div>
      <div>
        <div class="brand-title">Otto Atomic Slicer HUD</div>
        <div class="brand-subtitle">Cursor · VS Code · Windsurf · Antigravity · Kiro</div>
      </div>
    </div>
    <div class="header-actions">
      <div id="daemonBadge" class="badge-pill">⏳ Connecting...</div>
      <button type="button" class="btn-secondary btn-sm" data-command="refresh">↻ Refresh</button>
      <button type="button" class="btn-secondary btn-sm" data-command="toggleDaemon">Toggle Daemon</button>
    </div>
  </div>

  <div id="mainContainer">
    <!-- Active Atomic Slice Candidate -->
    <div class="section-card">
      <div class="section-title-row">
        <span class="section-title">Current Atomic Commit Candidate</span>
        <div style="display: flex; gap: 6px;">
          <button type="button" class="btn-secondary btn-sm" data-command="refineAi">✨ Refine with Gemini</button>
        </div>
      </div>

      <div class="commit-header-block">
        <div>
          <span id="commitTypeBadge" class="commit-type-badge type-chore">...</span>
          <span id="commitScope" style="font-family: var(--font-mono); font-size: 11px; color: var(--text-muted);">(connecting)</span>
        </div>
        <input id="commitTitleInput" class="commit-input" value="Connecting to Otto daemon..." readonly />
        <div class="compliance-meter">
          <span>LOC Threshold: <strong id="locCount">-- LOC</strong> (Max: 80 LOC)</span>
          <span id="complianceBadge" class="score-badge">⏳ Waiting for daemon...</span>
        </div>
      </div>

      <!-- Action Buttons -->
      <div style="display: flex; gap: 8px; margin-bottom: 12px;">
        <button id="commitAndPushBtn" type="button" class="btn-primary" style="flex: 1; justify-content: center; padding: 8px;" data-command="commitAndPush">
          ⚡ Commit & Push Stack to GitHub
        </button>
        <button type="button" class="btn-secondary" data-command="syncNow">
          Sync Remote Stack
        </button>
      </div>

      <!-- Diff Hunks Accordion -->
      <div class="section-title" style="margin-bottom: 8px;">Included Diff Hunks (<span id="hunkCount">0</span>)</div>
      <div id="hunksContainer">
        <div class="empty-state">Connecting to Otto daemon...</div>
      </div>
    </div>

    <!-- Pushed / Stacked PRs -->
    <div class="section-card">
      <div class="section-title-row">
        <span class="section-title">Stacked PRs on GitHub</span>
        <span id="pushedPrCount" class="badge-pill">0 PRs</span>
      </div>
      <div id="pushedStackContainer" class="stack-queue-list">
        <div class="empty-state">Connecting to Otto daemon...</div>
      </div>
    </div>

    <!-- Auth & Daemon Connection Telemetry -->
    <div class="clerk-info">
      <div>
        <span>🔒 <strong>Session:</strong> <span id="clerkAuthStatus">Checking connection...</span></span>
        <span id="clerkTokenPreview" style="margin-left: 6px; font-family: var(--font-mono); color: var(--accent);"></span>
      </div>
      <div style="display: flex; gap: 6px;">
        <button type="button" class="btn-secondary btn-sm" data-command="openSettings">⚙️ Settings</button>
      </div>
    </div>
  </div>

  <script nonce="${nonce}">
    const vscode = acquireVsCodeApi();
    const ALLOWED_TYPES = new Set(['feat', 'fix', 'refactor', 'test', 'docs', 'chore', 'perf']);
    let currentCandidate = null;
    let selectedHunkIds = new Set();

    function sendMessage(command, payload = {}) {
      vscode.postMessage({ command, ...payload });
    }

    document.addEventListener('click', (event) => {
      const target = event.target instanceof Element ? event.target.closest('button[data-command]') : null;
      if (!target) return;
      const command = target.getAttribute('data-command');
      if (!command) return;

      if (command === 'commitAndPush') {
        sendMessage('commitAndPush', {
          commitId: currentCandidate ? currentCandidate.id : undefined,
          selectedHunkIds: currentCandidate ? Array.from(selectedHunkIds) : undefined,
        });
        return;
      }

      sendMessage(command);
    });

    document.getElementById('hunksContainer').addEventListener('change', (event) => {
      const target = event.target;
      if (!(target instanceof HTMLInputElement) || !target.classList.contains('hunk-checkbox')) {
        return;
      }
      const index = Number(target.dataset.hunkIndex);
      const hunkId = target.dataset.hunkId || '';
      toggleHunkSelection(index, hunkId);
    });

    window.addEventListener('message', (event) => {
      const msg = event.data;
      if (!msg || typeof msg !== 'object') return;
      if (msg.command === 'setState') {
        renderState(msg.state, msg.daemonUrl, Boolean(msg.hasClerkSession));
      } else if (msg.command === 'setError') {
        const daemonBadge = document.getElementById('daemonBadge');
        daemonBadge.className = 'badge-pill paused';
        daemonBadge.textContent = '⚠️ Daemon Offline';
        if (!currentCandidate) {
          document.getElementById('commitTitleInput').value = 'Otto daemon offline';
          document.getElementById('complianceBadge').textContent = '⚠️ Disconnected';
          document.getElementById('hunksContainer').innerHTML =
            '<div class="empty-state">' + escapeHtml(msg.message || 'Cannot reach Otto daemon') + '</div>';
          document.getElementById('pushedStackContainer').innerHTML =
            '<div class="empty-state">Waiting for Otto daemon connection...</div>';
        }
      }
    });

    function updateSelectionSummary() {
      const commitBtn = document.getElementById('commitAndPushBtn');
      if (!currentCandidate) {
        document.getElementById('locCount').textContent = '0 LOC';
        document.getElementById('hunkCount').textContent = '0';
        commitBtn.disabled = false;
        return;
      }
      const hunks = Array.isArray(currentCandidate.hunks) ? currentCandidate.hunks : [];
      let selectedLoc = 0;
      for (const h of hunks) {
        if (selectedHunkIds.has(String(h.id || ''))) {
          selectedLoc += (Number(h.additions) || 0) + (Number(h.deletions) || 0);
        }
      }
      document.getElementById('locCount').textContent = selectedLoc + ' LOC';
      document.getElementById('hunkCount').textContent = selectedHunkIds.size + ' / ' + hunks.length;
      commitBtn.disabled = hunks.length > 0 && selectedHunkIds.size === 0;
    }

    function renderState(state, daemonUrl, hasClerkSession) {
      if (!state) return;

      // Daemon status
      const daemonBadge = document.getElementById('daemonBadge');
      if (state.daemonActive) {
        daemonBadge.className = 'badge-pill active';
        daemonBadge.textContent = '⚡ Auto-Pilot Active';
      } else {
        daemonBadge.className = 'badge-pill paused';
        daemonBadge.textContent = '⏸ Auto-Pilot Paused';
      }

      // Candidate commit unit
      const candidate = (state.stagedAtomicStack && state.stagedAtomicStack[0]) || null;
      currentCandidate = candidate;
      if (candidate) {
        const safeType = ALLOWED_TYPES.has(candidate.type) ? candidate.type : 'chore';
        const hunks = Array.isArray(candidate.hunks) ? candidate.hunks : [];
        selectedHunkIds = new Set(hunks.map((h, i) => String(h.id || ('hunk-' + i))));

        document.getElementById('commitTypeBadge').textContent = safeType;
        document.getElementById('commitTypeBadge').className = 'commit-type-badge type-' + safeType;
        document.getElementById('commitScope').textContent = '(' + String(candidate.scope || 'core') + ')';
        const titleInput = document.getElementById('commitTitleInput');
        titleInput.readOnly = false;
        titleInput.value = String(candidate.conventionalHeader || '');
        const score = Number.isFinite(Number(candidate.complianceScore)) ? Number(candidate.complianceScore) : 100;
        document.getElementById('complianceBadge').textContent = '🛡️ Senior Guardrails: ' + score + '% Compliant';

        // Render hunks with interactive inclusion checkboxes
        const hunksHtml = hunks.map((h, i) => {
          const idx = Number(i);
          const additions = Number(h.additions) || 0;
          const deletions = Number(h.deletions) || 0;
          const hunkId = String(h.id || ('hunk-' + idx));
          return \`
            <div class="hunk-item" id="hunk-row-\${idx}">
              <div class="hunk-header">
                <label style="display: flex; align-items: center; gap: 8px; cursor: pointer;">
                  <input type="checkbox" checked class="hunk-checkbox" id="chk-hunk-\${idx}" data-hunk-index="\${idx}" data-hunk-id="\${escapeHtml(hunkId)}" data-hunk-loc="\${additions + deletions}" />
                  <span class="hunk-file">\${escapeHtml(h.filePath || '')}</span>
                </label>
                <span class="hunk-stats">
                  <span class="stat-add">+\${additions}</span>
                  <span class="stat-del">-\${deletions}</span>
                </span>
              </div>
              <div class="hunk-snippet">\${escapeHtml(h.diffSnippet || h.summary || '')}</div>
            </div>
          \`;
        }).join('');
        document.getElementById('hunksContainer').innerHTML = hunksHtml || '<div class="empty-state">No hunks in current slice</div>';
        updateSelectionSummary();
      } else {
        selectedHunkIds = new Set();
        document.getElementById('commitTypeBadge').textContent = 'clean';
        document.getElementById('commitTypeBadge').className = 'commit-type-badge type-test';
        document.getElementById('commitScope').textContent = '(worktree)';
        const titleInput = document.getElementById('commitTitleInput');
        titleInput.readOnly = true;
        titleInput.value = 'No uncommitted changes in worktree';
        document.getElementById('complianceBadge').textContent = '🛡️ Senior Guardrails: Ready';
        document.getElementById('hunksContainer').innerHTML = '<div class="empty-state">Working tree clean. Changes from your coding agent will appear here automatically.</div>';
        updateSelectionSummary();
      }

      // Pushed Stack
      const pushed = state.pushedStack || [];
      document.getElementById('pushedPrCount').textContent = pushed.length + ' PRs';
      const pushedHtml = pushed.slice(0, 5).map((pr) => {
        const prNumber = Number.isFinite(Number(pr.prNumber)) ? Number(pr.prNumber) : 142;
        const additions = Number(pr.totalAdditions) || 0;
        const deletions = Number(pr.totalDeletions) || 0;
        return \`
          <div class="stack-row">
            <div>
              <strong style="color: var(--accent);">PR #\${prNumber}</strong>
              <span style="margin-left: 6px;">\${escapeHtml(pr.title || '')}</span>
            </div>
            <span style="font-family: var(--font-mono); font-size: 11px; color: var(--text-muted);">
              +\${additions}/-\${deletions} LOC
            </span>
          </div>
        \`;
      }).join('');
      document.getElementById('pushedStackContainer').innerHTML = pushedHtml || '<div class="empty-state">No pushed PRs yet</div>';

      // Auth & Daemon status (never expose clerkToken in DOM)
      document.getElementById('clerkAuthStatus').textContent = hasClerkSession
        ? 'Verified Extension Host Session'
        : 'Local Daemon Mode';
      document.getElementById('clerkTokenPreview').textContent = daemonUrl ? String(daemonUrl) : '';
    }

    function toggleHunkSelection(index, hunkId) {
      const chk = document.getElementById('chk-hunk-' + index);
      const row = document.getElementById('hunk-row-' + index);
      if (chk && row) {
        if (chk.checked) {
          if (hunkId) selectedHunkIds.add(hunkId);
          row.style.opacity = '1.0';
        } else {
          if (hunkId) selectedHunkIds.delete(hunkId);
          row.style.opacity = '0.4';
        }
        updateSelectionSummary();
      }
    }

    function escapeHtml(value) {
      if (value === null || value === undefined) return '';
      return String(value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
    }
  </script>
</body>
</html>`;
  }
}
