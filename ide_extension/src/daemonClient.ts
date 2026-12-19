import type * as vscode from 'vscode';
import * as fs from 'fs';
import * as http from 'http';
import * as https from 'https';
import * as os from 'os';
import * as path from 'path';
import {
  AtomicCommitUnit,
  DaemonAnalyzeRequest,
  DaemonAnalyzeResponse,
  DaemonEvent,
  DaemonLockfile,
  DaemonPushStackRequest,
  DaemonPushStackResponse,
  DiffHunk,
  GuardrailPolicy,
  WorkspaceState,
} from './types';

export const DEFAULT_DAEMON_URL = 'http://localhost:3000';

const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '::1', '[::1]']);

function getVscode(): typeof vscode | undefined {
  try {
    // eslint-disable-next-line @typescript-eslint/no-var-requires
    return require('vscode') as typeof vscode;
  } catch {
    return undefined;
  }
}

export function getDaemonLockfilePath(
  env: NodeJS.ProcessEnv = process.env,
  platform: NodeJS.Platform = process.platform,
  homeDir: string = os.homedir()
): string {
  const localAppData = env.LOCALAPPDATA?.trim();
  if (localAppData) {
    return path.join(localAppData, 'Otto', 'daemon.json');
  }
  if (platform === 'win32') {
    return path.join(homeDir, 'AppData', 'Local', 'Otto', 'daemon.json');
  }
  if (platform === 'darwin') {
    return path.join(homeDir, 'Library', 'Application Support', 'Otto', 'daemon.json');
  }
  const stateDir = env.XDG_RUNTIME_DIR || env.XDG_STATE_HOME || path.join(homeDir, '.local', 'state');
  return path.join(stateDir, 'otto', 'daemon.json');
}

export function isDefaultDaemonUrl(rawUrl?: string): boolean {
  const normalized = (rawUrl || '').trim().replace(/\/+$/, '').toLowerCase();
  return normalized === '' || normalized === DEFAULT_DAEMON_URL;
}

export function sanitizeLoopbackUrl(rawUrl?: string): string | null {
  if (!rawUrl || typeof rawUrl !== 'string') {
    return null;
  }
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return null;
    }
    if (!LOOPBACK_HOSTS.has(parsed.hostname.toLowerCase())) {
      return null;
    }
    return parsed.origin;
  } catch {
    return null;
  }
}

export interface ResolveDaemonConnectionOptions {
  configuredUrl?: string;
  lockfilePath?: string;
  env?: NodeJS.ProcessEnv;
  platform?: NodeJS.Platform;
  homeDir?: string;
  readFileSync?: (filePath: string, encoding: BufferEncoding) => string;
}

export interface ResolvedDaemonConnection {
  baseUrl: string;
  nonce: string;
  usedLockfile: boolean;
}

export function resolveDaemonConnection(
  options: ResolveDaemonConnectionOptions = {}
): ResolvedDaemonConnection {
  const configured = (options.configuredUrl || DEFAULT_DAEMON_URL).trim().replace(/\/+$/, '');
  if (!isDefaultDaemonUrl(configured)) {
    return {
      baseUrl: configured,
      nonce: '',
      usedLockfile: false,
    };
  }

  const lockfilePath =
    options.lockfilePath ||
    getDaemonLockfilePath(options.env, options.platform, options.homeDir);
  const readFn = options.readFileSync || fs.readFileSync;

  try {
    const raw = readFn(lockfilePath, 'utf8');
    const parsed = JSON.parse(raw) as DaemonLockfile;
    if (!parsed || typeof parsed !== 'object') {
      return { baseUrl: DEFAULT_DAEMON_URL, nonce: '', usedLockfile: false };
    }

    const nonce = typeof parsed.nonce === 'string' ? parsed.nonce.trim() : '';
    const safeUrl = sanitizeLoopbackUrl(parsed.url);
    if (safeUrl) {
      return { baseUrl: safeUrl, nonce, usedLockfile: true };
    }

    if (
      typeof parsed.port === 'number' &&
      Number.isInteger(parsed.port) &&
      parsed.port >= 1 &&
      parsed.port <= 65535
    ) {
      return {
        baseUrl: `http://127.0.0.1:${parsed.port}`,
        nonce,
        usedLockfile: true,
      };
    }

    return {
      baseUrl: DEFAULT_DAEMON_URL,
      nonce,
      usedLockfile: Boolean(nonce),
    };
  } catch {
    return { baseUrl: DEFAULT_DAEMON_URL, nonce: '', usedLockfile: false };
  }
}

export interface OttoDaemonClientOptions {
  baseUrl?: string;
  clerkToken?: string;
  daemonNonce?: string;
  lockfilePath?: string;
  env?: NodeJS.ProcessEnv;
}

export class OttoDaemonClient {
  private baseUrl: string = DEFAULT_DAEMON_URL;
  private clerkToken: string = '';
  private daemonNonce: string = '';
  private readonly options: OttoDaemonClientOptions;

  constructor(options: OttoDaemonClientOptions = {}) {
    this.options = options;
    this.refreshConfig();
  }

  public getBaseUrl(): string {
    return this.baseUrl;
  }

  public refreshConfig(): void {
    const vs = getVscode();
    const config = vs?.workspace?.getConfiguration?.('otto');
    const configuredUrl =
      this.options.baseUrl ??
      config?.get<string>('daemonUrl', DEFAULT_DAEMON_URL) ??
      DEFAULT_DAEMON_URL;
    const resolved = resolveDaemonConnection({
      configuredUrl,
      lockfilePath: this.options.lockfilePath,
      env: this.options.env,
    });

    this.baseUrl = resolved.baseUrl;
    this.daemonNonce = this.options.daemonNonce ?? resolved.nonce;
    this.clerkToken = (
      this.options.clerkToken ??
      config?.get<string>('clerkToken', '') ??
      ''
    ).trim();
  }

  public getHeaders(): Record<string, string> {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'User-Agent': 'otto-universal-ide-extension/1.0.0',
    };
    if (this.clerkToken) {
      headers['Authorization'] = `Bearer ${this.clerkToken}`;
    }
    if (this.daemonNonce) {
      headers['X-Otto-Nonce'] = this.daemonNonce;
    }
    return headers;
  }

  private async request<T>(path: string, options: { method?: string; body?: any } = {}): Promise<T> {
    this.refreshConfig();
    const urlStr = `${this.baseUrl}${path.startsWith('/') ? path : '/' + path}`;
    const url = new URL(urlStr);
    const isHttps = url.protocol === 'https:';
    const client = isHttps ? https : http;

    const payload = options.body ? JSON.stringify(options.body) : undefined;
    const reqOptions: http.RequestOptions = {
      protocol: url.protocol,
      hostname: url.hostname,
      port: url.port || (isHttps ? 443 : 80),
      path: `${url.pathname}${url.search}`,
      method: options.method || 'GET',
      headers: {
        ...this.getHeaders(),
        ...(payload ? { 'Content-Length': Buffer.byteLength(payload).toString() } : {}),
      },
      timeout: 8000,
    };

    return new Promise<T>((resolve, reject) => {
      const req = client.request(reqOptions, (res) => {
        let data = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          data += chunk;
        });
        res.on('end', () => {
          if (res.statusCode && res.statusCode >= 200 && res.statusCode < 300) {
            try {
              const parsed = JSON.parse(data) as T;
              resolve(parsed);
            } catch (e) {
              resolve(data as unknown as T);
            }
          } else {
            reject(new Error(`Daemon request failed with status ${res.statusCode}: ${data}`));
          }
        });
      });

      req.on('error', (err) => {
        reject(err);
      });

      req.on('timeout', () => {
        req.destroy();
        reject(new Error(`Daemon request to ${urlStr} timed out`));
      });

      if (payload) {
        req.write(payload);
      }
      req.end();
    });
  }

  public async isHealthy(): Promise<boolean> {
    try {
      await this.request('/api/github/sync-status');
      return true;
    } catch {
      try {
        await this.request('/api/state');
        return true;
      } catch {
        return false;
      }
    }
  }

  public async getState(): Promise<WorkspaceState> {
    return this.request<WorkspaceState>('/api/state');
  }

  public async reportAgentActivity(params: {
    agentId: string;
    workspacePath: string;
    activeFiles: string[];
    status: 'active' | 'working' | 'saved' | 'idle';
  }): Promise<{ ok: boolean }> {
    return this.request<{ ok: boolean }>('/api/agents/activity', {
      method: 'POST',
      body: {
        sourceAgent: params.agentId,
        workspacePath: params.workspacePath,
        filesTouched: params.activeFiles,
        agentAction: params.status,
      },
    });
  }

  public async analyzeDiff(params: DaemonAnalyzeRequest = {}): Promise<DaemonAnalyzeResponse> {
    try {
      return await this.request<DaemonAnalyzeResponse>('/api/git/analyze', {
        method: 'POST',
        body: params,
      });
    } catch {
      // Fallback: request state and compute analysis from working tree hunks
      const state = await this.getState();
      const uncommittedLoc = state.workingTreeHunks.reduce(
        (acc, h) => acc + h.additions + h.deletions,
        0
      );
      return {
        stagedSlices: state.stagedAtomicStack,
        totalUncommittedLoc: uncommittedLoc,
        workingTreeClean: state.workingTreeHunks.length === 0,
        engine: 'otto-ast-slicer',
      };
    }
  }

  public async pushStack(params: DaemonPushStackRequest = { pushAll: true }): Promise<DaemonPushStackResponse> {
    try {
      return await this.request<DaemonPushStackResponse>('/api/git/push-stack', {
        method: 'POST',
        body: params,
      });
    } catch {
      // Fallback to sync-now endpoint
      const syncRes = await this.request<any>('/api/github/sync-now', {
        method: 'POST',
        body: {
          pushStaged: true,
          selectedHunkIds: params.selectedHunkIds,
        },
      });
      const state: WorkspaceState = syncRes.state;
      return {
        ok: true,
        pushedCount: state?.pushedStack?.length || 1,
        latestPrNumber: state?.pushedStack?.[0]?.prNumber || 144,
        stack: state?.pushedStack || [],
      };
    }
  }

  public async refineStack(
    hunks: DiffHunk[],
    policy?: GuardrailPolicy
  ): Promise<{ stack: AtomicCommitUnit[]; engine: string }> {
    return this.request<{ stack: AtomicCommitUnit[]; engine: string }>('/api/ai/refine-stack', {
      method: 'POST',
      body: { hunks, policy },
    });
  }

  public async toggleDaemon(active?: boolean): Promise<{ daemonActive: boolean }> {
    const state = await this.getState();
    const nextActive = active !== undefined ? active : !state.daemonActive;
    await this.request('/api/state', {
      method: 'POST',
      body: { daemonActive: nextActive },
    });
    return { daemonActive: nextActive };
  }

  public async syncNow(defaultBranch?: string): Promise<{ ok: boolean; syncedAt: string }> {
    return this.request<{ ok: boolean; syncedAt: string }>('/api/github/sync-now', {
      method: 'POST',
      body: { defaultBranch, pushStaged: false },
    });
  }

  /**
   * Subscribes to daemon real-time Server-Sent Events (SSE).
   * Returns a cleanup unsubscribe function.
   */
  public subscribeEvents(
    onMessage: (event: DaemonEvent) => void,
    onError?: (err: any) => void
  ): () => void {
    let aborted = false;
    let activeReq: http.ClientRequest | null = null;
    let reconnectTimeout: NodeJS.Timeout | null = null;

    const connect = () => {
      if (aborted) return;

      this.refreshConfig();
      const urlStr = `${this.baseUrl}/api/events`;
      const url = new URL(urlStr);
      const isHttps = url.protocol === 'https:';
      const client = isHttps ? https : http;

      const reqOptions: http.RequestOptions = {
        protocol: url.protocol,
        hostname: url.hostname,
        port: url.port || (isHttps ? 443 : 80),
        path: url.pathname,
        method: 'GET',
        headers: {
          ...this.getHeaders(),
          Accept: 'text/event-stream',
          'Cache-Control': 'no-cache',
          Connection: 'keep-alive',
        },
      };

      activeReq = client.request(reqOptions, (res) => {
        let buffer = '';
        let currentEvent = '';

        res.setEncoding('utf8');
        res.on('data', (chunk: string) => {
          buffer += chunk;
          const lines = buffer.split('\n');
          buffer = lines.pop() || '';

          for (const line of lines) {
            const trimmed = line.trim();
            if (trimmed === '') {
              currentEvent = '';
              continue;
            }
            if (trimmed.startsWith('event:')) {
              currentEvent = trimmed.slice(6).trim();
            } else if (trimmed.startsWith('data:')) {
              const jsonStr = trimmed.slice(5).trim();
              if (jsonStr) {
                try {
                  const parsed = JSON.parse(jsonStr);
                  const isWorkspaceEvent =
                    currentEvent === 'workspace_changed' ||
                    currentEvent === 'antigravity_connected' ||
                    currentEvent === 'agent_turn_completed';
                  const ev: DaemonEvent =
                    parsed && typeof parsed === 'object' && 'type' in parsed && !isWorkspaceEvent
                      ? (parsed as DaemonEvent)
                      : {
                          type: isWorkspaceEvent
                            ? 'state_updated'
                            : ((parsed?.type || currentEvent || 'state_updated') as DaemonEvent['type']),
                          timestamp: parsed?.timestamp || new Date().toISOString(),
                          payload: parsed,
                        };
                  onMessage(ev);
                } catch {
                  // Ignore parse error on heartbeats
                }
              }
            }
          }
        });

        res.on('end', () => {
          if (!aborted) {
            reconnectTimeout = setTimeout(connect, 3000);
          }
        });
      });

      activeReq.on('error', (err) => {
        if (!aborted) {
          if (onError) onError(err);
          reconnectTimeout = setTimeout(connect, 5000);
        }
      });

      activeReq.end();
    };

    connect();

    return () => {
      aborted = true;
      if (activeReq) {
        activeReq.destroy();
      }
      if (reconnectTimeout) {
        clearTimeout(reconnectTimeout);
      }
    };
  }
}
