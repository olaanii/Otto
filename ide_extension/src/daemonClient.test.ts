import { describe, it } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as http from 'node:http';
import * as os from 'node:os';
import * as path from 'node:path';
import {
  DEFAULT_DAEMON_URL,
  OttoDaemonClient,
  getDaemonLockfilePath,
  resolveDaemonConnection,
  sanitizeLoopbackUrl,
} from './daemonClient';
import {
  OttoHudPanel,
  escapeHtml,
  filterSelectedHunks,
  normalizeSelectedHunkIds,
} from './hudPanel';
import { DiffHunk } from './types';

describe('Windows daemon lockfile path & URL resolution', () => {
  it('resolves %LOCALAPPDATA%\\Otto\\daemon.json when LOCALAPPDATA is set', () => {
    const resolved = getDaemonLockfilePath(
      { LOCALAPPDATA: 'D:\\Users\\otto\\AppData\\Local' },
      'win32',
      'C:\\Users\\fallback'
    );
    assert.equal(resolved, path.join('D:\\Users\\otto\\AppData\\Local', 'Otto', 'daemon.json'));
  });

  it('falls back to homeDir AppData\\Local on win32 when LOCALAPPDATA is unset', () => {
    const resolved = getDaemonLockfilePath({}, 'win32', 'C:\\Users\\alice');
    assert.equal(resolved, path.join('C:\\Users\\alice', 'AppData', 'Local', 'Otto', 'daemon.json'));
  });

  it('resolves dynamic loopback url and nonce from lockfile when daemonUrl is default', () => {
    const conn = resolveDaemonConnection({
      configuredUrl: DEFAULT_DAEMON_URL,
      lockfilePath: 'D:\\fake\\Otto\\daemon.json',
      readFileSync: () => JSON.stringify({ url: 'http://127.0.0.1:4821/', port: 4821, nonce: 'secret-nonce' }),
    });
    assert.deepEqual(conn, {
      baseUrl: 'http://127.0.0.1:4821',
      nonce: 'secret-nonce',
      usedLockfile: true,
    });
  });

  it('resolves 127.0.0.1:<port> when lockfile only specifies port', () => {
    const conn = resolveDaemonConnection({
      configuredUrl: 'http://localhost:3000/',
      lockfilePath: 'D:\\fake\\Otto\\daemon.json',
      readFileSync: () => JSON.stringify({ port: 5123, nonce: 'n-5123' }),
    });
    assert.deepEqual(conn, {
      baseUrl: 'http://127.0.0.1:5123',
      nonce: 'n-5123',
      usedLockfile: true,
    });
  });

  it('rejects non-loopback lockfile URLs and falls back safely', () => {
    assert.equal(sanitizeLoopbackUrl('https://evil.example.com:3000'), null);
    assert.equal(sanitizeLoopbackUrl('http://localhost:4100/extra'), 'http://localhost:4100');

    const conn = resolveDaemonConnection({
      configuredUrl: DEFAULT_DAEMON_URL,
      lockfilePath: 'D:\\fake\\Otto\\daemon.json',
      readFileSync: () => JSON.stringify({ url: 'https://evil.example.com', port: 4321, nonce: 'n1' }),
    });
    assert.deepEqual(conn, {
      baseUrl: 'http://127.0.0.1:4321',
      nonce: 'n1',
      usedLockfile: true,
    });
  });

  it('does not override an explicit non-default otto.daemonUrl', () => {
    const conn = resolveDaemonConnection({
      configuredUrl: 'http://127.0.0.1:9001/',
      lockfilePath: 'D:\\fake\\Otto\\daemon.json',
      readFileSync: () => JSON.stringify({ url: 'http://127.0.0.1:4821', nonce: 'ignored' }),
    });
    assert.deepEqual(conn, {
      baseUrl: 'http://127.0.0.1:9001',
      nonce: '',
      usedLockfile: false,
    });
  });

  it('falls back to default URL when lockfile is missing or malformed', () => {
    const missing = resolveDaemonConnection({
      configuredUrl: DEFAULT_DAEMON_URL,
      lockfilePath: 'D:\\nonexistent\\Otto\\daemon.json',
    });
    assert.deepEqual(missing, {
      baseUrl: DEFAULT_DAEMON_URL,
      nonce: '',
      usedLockfile: false,
    });

    const malformed = resolveDaemonConnection({
      configuredUrl: DEFAULT_DAEMON_URL,
      lockfilePath: 'D:\\fake\\daemon.json',
      readFileSync: () => '{bad json',
    });
    assert.deepEqual(malformed, {
      baseUrl: DEFAULT_DAEMON_URL,
      nonce: '',
      usedLockfile: false,
    });
  });
});

describe('OttoDaemonClient HTTP headers & selectedHunkIds transport', () => {
  it('discovers port from lockfile and sends X-Otto-Nonce + Authorization + selectedHunkIds', async () => {
    const capturedRequests: Array<{
      url: string | undefined;
      method: string | undefined;
      nonceHeader: string | string[] | undefined;
      authHeader: string | string[] | undefined;
      body: string;
    }> = [];

    const server = http.createServer((req, res) => {
      let body = '';
      req.setEncoding('utf8');
      req.on('data', (chunk) => {
        body += chunk;
      });
      req.on('end', () => {
        capturedRequests.push({
          url: req.url,
          method: req.method,
          nonceHeader: req.headers['x-otto-nonce'],
          authHeader: req.headers['authorization'],
          body,
        });
        res.setHeader('Content-Type', 'application/json');
        if (req.url === '/api/git/push-stack') {
          res.end(JSON.stringify({ ok: true, pushedCount: 1, latestPrNumber: 145, stack: [] }));
        } else {
          res.end(JSON.stringify({ daemonActive: true, workingTreeHunks: [], stagedAtomicStack: [], pushedStack: [] }));
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address();
    assert.ok(addr && typeof addr === 'object');

    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'otto-ext-test-'));
    const lockfilePath = path.join(tmpDir, 'daemon.json');
    fs.writeFileSync(
      lockfilePath,
      JSON.stringify({ port: addr.port, nonce: 'lock-nonce-xyz' }),
      'utf8'
    );

    try {
      const client = new OttoDaemonClient({
        lockfilePath,
        clerkToken: 'clerk-test-jwt',
      });
      assert.equal(client.getBaseUrl(), `http://127.0.0.1:${addr.port}`);

      const pushRes = await client.pushStack({
        commitIds: ['commit-1'],
        selectedHunkIds: ['h1', 'h3'],
        pushAll: false,
      });
      assert.equal(pushRes.ok, true);
      assert.equal(pushRes.latestPrNumber, 145);

      await client.reportAgentActivity({
        agentId: 'vscode',
        workspacePath: 'C:\\work\\otto',
        activeFiles: ['lib/main.dart'],
        status: 'working',
      });
      await client.reportAgentActivity({
        agentId: 'vscode',
        workspacePath: 'C:\\work\\otto',
        activeFiles: [],
        status: 'active',
      });

      assert.equal(capturedRequests.length, 3);
      assert.equal(capturedRequests[0].url, '/api/git/push-stack');
      assert.equal(capturedRequests[0].nonceHeader, 'lock-nonce-xyz');
      assert.equal(capturedRequests[0].authHeader, 'Bearer clerk-test-jwt');
      assert.deepEqual(JSON.parse(capturedRequests[0].body), {
        commitIds: ['commit-1'],
        selectedHunkIds: ['h1', 'h3'],
        pushAll: false,
      });
      assert.equal(capturedRequests[1].url, '/api/agents/activity');
      assert.equal(capturedRequests[1].method, 'POST');
      assert.equal(capturedRequests[1].nonceHeader, 'lock-nonce-xyz');
      assert.deepEqual(JSON.parse(capturedRequests[1].body), {
        sourceAgent: 'vscode',
        workspacePath: 'C:\\work\\otto',
        filesTouched: ['lib/main.dart'],
        agentAction: 'working',
      });
      assert.equal(capturedRequests[2].url, '/api/agents/activity');
      assert.deepEqual(JSON.parse(capturedRequests[2].body), {
        sourceAgent: 'vscode',
        workspacePath: 'C:\\work\\otto',
        filesTouched: [],
        agentAction: 'active',
      });
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  });
});

describe('escapeHtml and selective hunk filtering helpers', () => {
  it('escapes HTML special characters in file paths and snippets', () => {
    const xssFilePath = 'src/<img src=x onerror="alert(1)">\'evil&.ts';
    const escaped = escapeHtml(xssFilePath);
    assert.equal(
      escaped,
      'src/&lt;img src=x onerror=&quot;alert(1)&quot;&gt;&#39;evil&amp;.ts'
    );
    assert.equal(escapeHtml(null), '');
    assert.equal(escapeHtml(undefined), '');
    assert.equal(escapeHtml('ide_extension/src/hudPanel.ts'), 'ide_extension/src/hudPanel.ts');
  });

  it('normalizes and filters hunks by selectedHunkIds', () => {
    const hunks: DiffHunk[] = [
      { id: 'h1', filePath: 'a.ts', moduleScope: 'core', intent: 'feat', summary: 'a', additions: 5, deletions: 1, diffSnippet: '+a' },
      { id: 'h2', filePath: 'b.ts', moduleScope: 'core', intent: 'feat', summary: 'b', additions: 3, deletions: 0, diffSnippet: '+b' },
      { id: 'h3', filePath: 'c.ts', moduleScope: 'test', intent: 'test', summary: 'c', additions: 8, deletions: 2, diffSnippet: '+c' },
    ];

    assert.deepEqual(normalizeSelectedHunkIds(undefined), undefined);
    assert.deepEqual(normalizeSelectedHunkIds([' h1 ', 'h3', 'h1', '']), ['h1', 'h3']);
    assert.deepEqual(normalizeSelectedHunkIds([]), []);

    assert.deepEqual(
      filterSelectedHunks(hunks, ['h1', 'h3']).map((h) => h.id),
      ['h1', 'h3']
    );
    assert.deepEqual(filterSelectedHunks(hunks, []), []);
    assert.deepEqual(
      filterSelectedHunks(hunks, undefined).map((h) => h.id),
      ['h1', 'h2', 'h3']
    );
  });

  it('generates strict CSP webview HTML without placeholder commit or inline handlers', () => {
    const getHtml = Reflect.get(OttoHudPanel.prototype, 'getHtmlForWebview') as () => string;
    const html = getHtml.call({});

    const cspMatch = html.match(
      /<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-([0-9a-f]+)'; connect-src http:\/\/127\.0\.0\.1:\* http:\/\/localhost:\*;">/
    );
    assert.ok(cspMatch, 'Expected strict nonce-based CSP meta tag');
    const nonce = cspMatch[1];
    assert.ok(html.includes(`<script nonce="${nonce}">`), 'Expected matching nonce on <script> tag');

    assert.equal(html.includes('feat(auth): add PKCE challenge verifier exchange'), false);
    assert.equal(html.includes('52 LOC'), false);
    assert.equal(html.includes('msg.clerkToken'), false);
    assert.equal(html.includes('onclick='), false);
    assert.equal(html.includes('onchange='), false);
    assert.ok(html.includes('Connecting to Otto daemon...'));
    assert.ok(html.includes('${escapeHtml(h.filePath || \'\')}'));
  });
});
