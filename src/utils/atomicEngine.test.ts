import test from 'node:test';
import assert from 'node:assert/strict';
import {
  classifyFileAndHunkIntent,
  evaluateCommitCompliance,
  formatConventionalHeader,
  generateIdeExtensionBundle,
  parseRawPatchOrPromptInput,
  sliceHunksIntoAtomicCommits,
  splitAtomicCommit,
} from './atomicEngine';
import {
  AtomicCommitUnit,
  DiffHunk,
  GitHubConnectionConfig,
  GuardrailPolicy,
} from '../types/git';

const DEFAULT_POLICY: GuardrailPolicy = {
  maxLocPerCommit: 120,
  maxFilesPerCommit: 3,
  enforceConventionalCommits: true,
  isolateBrainstormingDocs: true,
  requireTestsForFeatFix: true,
  autoCommitCadenceMinutes: 15,
  autoPushToGitHub: true,
  branchPrefix: 'atomik/',
  baseBranch: 'main',
};

test('classifyFileAndHunkIntent separates brainstorming docs, tests, bugfixes, and features', () => {
  const planDoc = classifyFileAndHunkIntent(
    'docs/roadmap-brainstorm.md',
    '+ ## Q4 Goals and Prompt Brainstorming',
    'Brainstorm next billing architecture'
  );
  assert.equal(planDoc.intent, 'docs');
  assert.equal(planDoc.isBrainstormOrPlan, true);

  const unitTest = classifyFileAndHunkIntent(
    'src/checkout/stripe.test.ts',
    '+ test("verifies signature")',
    'Add unit test'
  );
  assert.equal(unitTest.intent, 'test');
  assert.equal(unitTest.isBrainstormOrPlan, false);

  const bugFix = classifyFileAndHunkIntent(
    'src/auth/tokenRefresh.ts',
    '+ if (!token) return null; // guard against race condition',
    'Fix token refresh race condition bug'
  );
  assert.equal(bugFix.intent, 'fix');
  assert.equal(bugFix.scope, 'auth');
});

test('evaluateCommitCompliance flags oversized bulk commits and mixed intents', () => {
  const bulkHunks: DiffHunk[] = [
    {
      id: 'h1',
      filePath: 'src/auth/login.ts',
      moduleScope: 'auth',
      intent: 'feat',
      summary: 'add passkey login flow',
      additions: 110,
      deletions: 35,
      diffSnippet: '@@ -1,35 +1,110 @@',
    },
    {
      id: 'h2',
      filePath: 'docs/brainstorm-notes.md',
      moduleScope: 'plans',
      intent: 'docs',
      summary: 'capture antigravity prompt ideas',
      additions: 40,
      deletions: 0,
      diffSnippet: '@@ -0,0 +1,40 @@',
      isBrainstormOrPlan: true,
    },
  ];

  const result = evaluateCommitCompliance(
    {
      type: 'feat',
      scope: 'auth',
      title: 'add passkey login flow and notes',
      hunks: bulkHunks,
    },
    DEFAULT_POLICY
  );

  assert.equal(result.totalLoc, 185);
  assert.equal(result.complianceScore < 60, true);
  assert.equal(result.violations.length >= 3, true);
});

test('sliceHunksIntoAtomicCommits decomposes bulk mixed working tree into ordered atomic stack', () => {
  const mixedBulkHunks: DiffHunk[] = [
    {
      id: 'h-doc',
      filePath: 'docs/antigravity-plan.md',
      moduleScope: 'plans',
      intent: 'docs',
      summary: 'outline multi-region webhook retry goals',
      additions: 48,
      deletions: 4,
      diffSnippet: '@@ -1,4 +1,48 @@',
      isBrainstormOrPlan: true,
    },
    {
      id: 'h-feat-1',
      filePath: 'src/webhooks/dispatcher.ts',
      moduleScope: 'webhooks',
      intent: 'feat',
      summary: 'implement exponential backoff webhook dispatcher',
      additions: 72,
      deletions: 14,
      diffSnippet: '@@ -10,14 +10,72 @@',
    },
    {
      id: 'h-feat-2',
      filePath: 'src/webhooks/queue.ts',
      moduleScope: 'webhooks',
      intent: 'feat',
      summary: 'add dead-letter queue persistence handler',
      additions: 64,
      deletions: 10,
      diffSnippet: '@@ -5,10 +5,64 @@',
    },
    {
      id: 'h-refactor',
      filePath: 'src/types/webhook.ts',
      moduleScope: 'webhooks',
      intent: 'refactor',
      summary: 'extract strict webhook payload contracts',
      additions: 36,
      deletions: 8,
      diffSnippet: '@@ -1,8 +1,36 @@',
    },
    {
      id: 'h-test',
      filePath: 'src/webhooks/dispatcher.test.ts',
      moduleScope: 'webhooks',
      intent: 'test',
      summary: 'verify retry jitter and dead-letter promotion',
      additions: 58,
      deletions: 2,
      diffSnippet: '@@ -1,2 +1,58 @@',
    },
  ];

  const atomicStack = sliceHunksIntoAtomicCommits(mixedBulkHunks, DEFAULT_POLICY);

  assert.equal(atomicStack.length, 5);

  for (const unit of atomicStack) {
    assert.equal(
      unit.totalLoc <= DEFAULT_POLICY.maxLocPerCommit,
      true,
      `Commit ${unit.conventionalHeader} exceeded max LOC with ${unit.totalLoc}`
    );
    assert.equal(unit.complianceScore, 100);
    assert.equal(unit.violations.length, 0);
  }

  assert.equal(atomicStack[0].type, 'refactor');
  assert.equal(atomicStack[0].parentBranch, 'main');
  assert.equal(atomicStack[1].type, 'feat');
  assert.equal(atomicStack[1].parentBranch, atomicStack[0].branchName);

  const docsCommit = atomicStack[atomicStack.length - 1];
  assert.equal(docsCommit.type, 'docs');
  assert.equal(docsCommit.parentBranch, 'main');
});

test('splitAtomicCommit cleanly separates selected hunks into a chained child commit', () => {
  const hunks: DiffHunk[] = [
    {
      id: 'h-a',
      filePath: 'src/billing/invoice.ts',
      moduleScope: 'billing',
      intent: 'feat',
      summary: 'calculate prorated seat credits',
      additions: 40,
      deletions: 10,
      diffSnippet: '@@ -1,10 +1,40 @@',
    },
    {
      id: 'h-b',
      filePath: 'src/billing/receipt.ts',
      moduleScope: 'billing',
      intent: 'feat',
      summary: 'render itemized PDF tax breakdown',
      additions: 35,
      deletions: 5,
      diffSnippet: '@@ -1,5 +1,35 @@',
    },
  ];

  const [initial] = sliceHunksIntoAtomicCommits(hunks, DEFAULT_POLICY);
  assert.equal(initial.hunks.length, 2);

  const splitResult = splitAtomicCommit(initial, ['h-b'], DEFAULT_POLICY);
  assert.ok(splitResult);
  const [first, second] = splitResult;
  assert.equal(first.hunks.length, 1);
  assert.equal(second.hunks.length, 1);
  assert.equal(second.parentBranch, first.branchName);
  assert.equal(first.totalLoc, 50);
  assert.equal(second.totalLoc, 40);
});

test('parseRawPatchOrPromptInput and generateIdeExtensionBundle validate and output extension configs', () => {
  const emptyCheck = parseRawPatchOrPromptInput({ promptText: '   ', rawFilesInput: 'src/a.ts' });
  assert.equal(emptyCheck.valid, false);
  assert.ok(emptyCheck.error);

  const validCheck = parseRawPatchOrPromptInput({
    promptText: 'Fix session timeout bug and update roadmap plan',
    rawFilesInput:
      'src/auth/session.ts | +38 -9 | Guard against expired refresh token\ndocs/session-plan.md | +24 -0 | Document session lifecycle goals',
    sourceAgent: 'cursor',
  });
  assert.equal(validCheck.valid, true);
  assert.equal(validCheck.hunks.length, 2);
  assert.equal(validCheck.hunks[0].sourceAgent, 'cursor');
  assert.equal(
    formatConventionalHeader('fix', 'auth', 'Guard against expired refresh token'),
    'fix(auth): guard against expired refresh token'
  );

  const bundle = generateIdeExtensionBundle(DEFAULT_POLICY, {
    owner: 'olaniketema',
    repo: 'antigravity-core-platform',
    defaultBranch: 'main',
  });
  assert.ok(bundle.extensionManifestJson.includes('onStartupFinished'));
  assert.ok(bundle.extensionJs.includes('vscode.workspace.onDidSaveTextDocument'));
  assert.ok(bundle.mcpConfigJson.includes('mcpServers'));
});

test('resolvePrStatusBadgeMeta and summarizeThirtyDayCadence map PR statuses and 30-day activity metrics', async () => {
  const { resolvePrStatusBadgeMeta, summarizeThirtyDayCadence } = await import('./atomicEngine');

  const openBadge = resolvePrStatusBadgeMeta('pr_open');
  assert.equal(openBadge.label, 'Open');
  assert.equal(openBadge.statusKey, 'open');

  const mergedBadge = resolvePrStatusBadgeMeta('merged');
  assert.equal(mergedBadge.label, 'Merged');
  assert.equal(mergedBadge.statusKey, 'merged');

  const draftBadge = resolvePrStatusBadgeMeta('draft');
  assert.equal(draftBadge.label, 'Draft');
  assert.equal(draftBadge.statusKey, 'draft');

  const summary = summarizeThirtyDayCadence([
    {
      date: '2026-11-05',
      label: 'Nov 5',
      atomicCommitsCount: 10,
      prsStackedCount: 3,
      avgLocPerCommit: 80,
      bulkCommitsPrevented: 3,
    },
    {
      date: '2026-11-06',
      label: 'Today',
      atomicCommitsCount: 14,
      prsStackedCount: 5,
      avgLocPerCommit: 68,
      bulkCommitsPrevented: 4,
    },
  ]);

  assert.equal(summary.totalCommits, 24);
  assert.equal(summary.totalStackedPrs, 8);
  assert.equal(summary.totalBulkPrevented, 7);
  assert.equal(summary.peakDayLabel, 'Today');
  assert.equal(summary.peakDayCommits, 14);
});

test('centralized hotkeyManager serializes keyboard events, matches shortcuts, and exports IDE keybindings', async () => {
  const {
    DEFAULT_HOTKEY_BINDINGS,
    applyHotkeyPreset,
    formatComboKeycaps,
    formatCompactShortcut,
    generateIdeKeybindingsConfig,
    matchKeyboardEventToAction,
    serializeKeyboardEvent,
  } = await import('./hotkeyManager');

  assert.deepEqual(formatComboKeycaps('Alt+Shift+C'), ['⌥ Alt', '⇧ Shift', 'C']);
  assert.equal(formatCompactShortcut('Alt+Shift+Q'), '⌥⇧Q');

  const combo = serializeKeyboardEvent({
    key: 'Ç',
    code: 'KeyC',
    altKey: true,
    shiftKey: true,
    ctrlKey: false,
    metaKey: false,
  });
  assert.equal(combo, 'Alt+Shift+C');

  const matchedCommit = matchKeyboardEventToAction(
    {
      key: 'c',
      code: 'KeyC',
      altKey: true,
      shiftKey: true,
      ctrlKey: false,
      metaKey: false,
    },
    DEFAULT_HOTKEY_BINDINGS
  );
  assert.equal(matchedCommit, 'trigger_quick_atomic_commit');

  const ctrlPreset = applyHotkeyPreset('ctrl_shift');
  assert.equal(ctrlPreset[0].combo, 'Ctrl+Shift+C');

  const cursorExport = generateIdeKeybindingsConfig(DEFAULT_HOTKEY_BINDINGS, 'cursor');
  assert.ok(cursorExport.includes('atomikgit.quickAtomicCommit'));
  assert.ok(cursorExport.includes('"hostIde": "cursor"'));
});

const TEST_CONNECTED_GITHUB_CONFIG: GitHubConnectionConfig = {
  owner: 'olaniketema',
  repo: 'antigravity-core-platform',
  defaultBranch: 'main',
  connected: true,
  lastSyncedAt: '2026-11-30T10:00:00.000Z',
  mode: 'github_rest_api',
};

const TEST_WORKING_TREE_HUNKS: DiffHunk[] = [
  {
    id: 'test-hunk-refactor-payment',
    filePath: 'src/types/payment.ts',
    moduleScope: 'payment',
    intent: 'refactor',
    summary: 'extract strict webhook signature and retry contracts',
    additions: 24,
    deletions: 8,
    diffSnippet: `@@ -10,8 +10,16 @@ export type PaymentProvider = 'stripe' | 'adyen';
-export interface LegacyWebhookPayload {
-  rawBody: any;
-}
+export interface WebhookEventPayload {
+  readonly id: string;
+  readonly signature: string;
+  readonly timestampSec: number;
+  readonly rawBody: string;
+}
+export interface RetryPolicyConfig {
+  readonly maxAttempts: number;
+  readonly baseDelayMs: number;
+}`,
    isBrainstormOrPlan: false,
  },
  {
    id: 'test-hunk-feat-crypto',
    filePath: 'src/payment/signatureCrypto.ts',
    moduleScope: 'payment',
    intent: 'feat',
    summary: 'enforce timing-safe HMAC webhook signature verification',
    additions: 36,
    deletions: 6,
    diffSnippet: `@@ -14,6 +14,16 @@ import { createHmac, timingSafeEqual } from 'node:crypto';
 export function verifyWebhookHmac(payload: string, expectedHex: string, secret: string): boolean {
-  return payload.length > 0 && expectedHex.length > 0;
+  const computed = createHmac('sha256', secret).update(payload).digest();
+  const provided = Buffer.from(expectedHex, 'hex');
+  if (computed.length !== provided.length) {
+    return false;
+  }
+  return timingSafeEqual(computed, provided);
 }
+export function assertFreshTimestamp(timestampSec: number, nowSec: number): void {
+  if (Math.abs(nowSec - timestampSec) > 300) {
+    throw new Error('Expired webhook signature timestamp');
+  }
+}`,
    isBrainstormOrPlan: false,
  },
  {
    id: 'test-hunk-feat-handler',
    filePath: 'src/payment/webhookHandler.ts',
    moduleScope: 'payment',
    intent: 'feat',
    summary: 'wire verified signature checks into webhook ingress handler',
    additions: 32,
    deletions: 4,
    diffSnippet: `@@ -18,4 +18,14 @@ import { verifyWebhookHmac } from './signatureCrypto';
 export async function handlePaymentWebhook(rawBody: string, signature: string, secret: string) {
-  return { accepted: Boolean(rawBody) };
+  if (!verifyWebhookHmac(rawBody, signature, secret)) {
+    return { accepted: false, status: 401 };
+  }
+  return { accepted: true, status: 202 };
 }`,
    isBrainstormOrPlan: false,
  },
  {
    id: 'test-hunk-fix-payment-types',
    filePath: 'src/types/payment.ts',
    moduleScope: 'payment',
    intent: 'fix',
    summary: 'guard dead-letter retry queue against duplicate webhook replay',
    additions: 22,
    deletions: 6,
    diffSnippet: `@@ -12,6 +12,14 @@ export interface WebhookEventPayload {
   readonly id: string;
   readonly signature: string;
+  readonly idempotencyKey: string;
+  readonly deliveryAttempt: number;
 }
 export interface RetryPolicyConfig {
   readonly maxAttempts: number;
+  readonly deadLetterAfterMs: number;
 }`,
    isBrainstormOrPlan: false,
  },
  {
    id: 'test-hunk-fix-retry-queue',
    filePath: 'src/payment/retryQueue.ts',
    moduleScope: 'payment',
    intent: 'fix',
    summary: 'prevent infinite dead-letter retry loop on malformed payloads',
    additions: 30,
    deletions: 8,
    diffSnippet: `@@ -18,8 +18,18 @@ export async function enqueueWebhookRetry(eventId: string, attempt: number) {
-  return { queued: true, attempt: attempt + 1 };
+  if (!eventId || attempt >= 5) {
+    return { queued: false, deadLettered: true, attempt };
+  }
+  return { queued: true, deadLettered: false, attempt: attempt + 1 };
 }`,
    isBrainstormOrPlan: false,
  },
  {
    id: 'test-hunk-test-handler',
    filePath: 'src/payment/webhookHandler.test.ts',
    moduleScope: 'payment',
    intent: 'test',
    summary: 'verify timing-safe signature rejection and retry queue bounds',
    additions: 44,
    deletions: 4,
    diffSnippet: `@@ -12,4 +12,16 @@ import assert from 'node:assert/strict';
 import test from 'node:test';
+import { verifyWebhookHmac } from './signatureCrypto';
+import { enqueueWebhookRetry } from './retryQueue';
+
+test('rejects invalid HMAC signatures and caps retry queue', async () => {
+  assert.equal(verifyWebhookHmac('body', '00', 'secret'), false);
+  const dlq = await enqueueWebhookRetry('evt_1', 5);
+  assert.equal(dlq.deadLettered, true);
+  assert.equal(dlq.queued, false);
+});`,
    isBrainstormOrPlan: false,
    hasCoupledTest: true,
  },
  {
    id: 'test-hunk-docs-plan',
    filePath: 'docs/antigravity-brainstorm-ledger.md',
    moduleScope: 'plans',
    intent: 'docs',
    summary: 'document payment webhook idempotency architecture notes',
    additions: 32,
    deletions: 4,
    diffSnippet: `@@ -1,4 +1,14 @@
-# Draft Webhook Notes
+# Payment Webhook Idempotency Plan
+
+## Goals
+- Enforce timing-safe HMAC verification before ingress dispatch
+- Bound dead-letter retry attempts to five deliveries
+- Isolate architecture planning notes from runtime code slices
+- Track idempotency keys across stacked PR deployments
+- Validate failover replay handling in staging`,
    isBrainstormOrPlan: true,
  },
];

const TEST_PUSHED_STACK: AtomicCommitUnit[] = [
  {
    id: 'commit-pushed-142',
    type: 'feat',
    scope: 'db',
    title: 'add idempotency key unique index to ledger table',
    conventionalHeader: 'feat(db): add idempotency key unique index to ledger table',
    bodyBullets: [
      'src/db/schema.ts: Add idempotency key unique index (+28 / -4 LOC)',
      'src/db/migrations/004_ledger_idx.sql: Backfill composite lookup index (+18 / -2 LOC)',
    ],
    branchName: 'atomik/feat-db-1',
    parentBranch: 'main',
    hunks: [
      {
        id: 'pushed-142-h1',
        filePath: 'src/db/schema.ts',
        moduleScope: 'db',
        intent: 'feat',
        summary: 'add idempotency key column and unique index',
        additions: 28,
        deletions: 4,
        diffSnippet: `@@ -22,4 +22,12 @@ export interface LedgerRecord {
   readonly id: string;
+  readonly idempotencyKey: string;
+  readonly processedAtIso: string;
 }
+export function assertUniqueIdempotencyKey(key: string): void {
+  if (!key.trim()) {
+    throw new Error('idempotencyKey is required');
+  }
+}`,
      },
      {
        id: 'pushed-142-h2',
        filePath: 'src/db/migrations/004_ledger_idx.sql',
        moduleScope: 'db',
        intent: 'feat',
        summary: 'backfill composite lookup index on ledger records',
        additions: 18,
        deletions: 2,
        diffSnippet: `@@ -1,2 +1,10 @@
--- pending index
+-- Create unique idempotency index for webhook ledger
+CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS idx_ledger_idempotency_key
+  ON ledger_records (idempotency_key);
+CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_ledger_created_at
+  ON ledger_records (created_at DESC);`,
      },
    ],
    totalAdditions: 46,
    totalDeletions: 6,
    totalLoc: 52,
    reviewMinutes: 3,
    complianceScore: 100,
    violations: [],
    status: 'pr_open',
    sha: 'a1b2c3d',
    prNumber: 142,
    createdAt: '2026-11-29T18:00:00.000Z',
    sourceAgent: 'antigravity',
  },
  {
    id: 'commit-pushed-141',
    type: 'refactor',
    scope: 'auth',
    title: 'extract strict session token validator contract',
    conventionalHeader: 'refactor(auth): extract strict session token validator contract',
    bodyBullets: [
      'src/auth/sessionContract.ts: Define typed session validator interface (+24 / -6 LOC)',
    ],
    branchName: 'atomik/refactor-auth-0',
    parentBranch: 'main',
    hunks: [
      {
        id: 'pushed-141-h1',
        filePath: 'src/auth/sessionContract.ts',
        moduleScope: 'auth',
        intent: 'refactor',
        summary: 'define typed session validator interface',
        additions: 24,
        deletions: 6,
        diffSnippet: `@@ -4,6 +4,16 @@ export interface SessionTokenPayload {
   readonly sub: string;
+  readonly issuedAtSec: number;
+  readonly expiresAtSec: number;
+}
+export interface SessionValidator {
+  verify(token: string): Promise<SessionTokenPayload>;
+  revoke(sessionId: string): Promise<void>;
+}`,
      },
    ],
    totalAdditions: 24,
    totalDeletions: 6,
    totalLoc: 30,
    reviewMinutes: 2,
    complianceScore: 100,
    violations: [],
    status: 'merged',
    sha: 'e4f5a6b',
    prNumber: 141,
    createdAt: '2026-11-28T16:30:00.000Z',
    sourceAgent: 'antigravity',
  },
];

test('parseUnifiedDiffLines and resolveCommitRealHunks parse exact line numbers and replace empty or placeholder hunks', async () => {
  const {
    isPlaceholderDiffSnippet,
    parseUnifiedDiffLines,
    resolveCommitRealHunks,
  } = await import('./atomicEngine');

  // Every fixture pushed commit must have non-empty, non-placeholder diff hunks
  for (const unit of TEST_PUSHED_STACK) {
    assert.ok(unit.hunks.length >= 1, `Expected hunks for ${unit.id}`);
    for (const h of unit.hunks) {
      assert.equal(isPlaceholderDiffSnippet(h.diffSnippet), false);
    }
  }

  // Test line number calculation starting from @@ -18,12 +18,31 @@
  const parsed = parseUnifiedDiffLines(
    `@@ -18,4 +18,5 @@ import { createHmac } from 'node:crypto';\n const tolerance = 300;\n-return false;\n+const verified = true;\n+return verified;`
  );
  assert.equal(parsed[0].type, 'hunk_header');
  assert.equal(parsed[1].type, 'context');
  assert.equal(parsed[1].oldLineNumber, 18);
  assert.equal(parsed[1].newLineNumber, 18);
  assert.equal(parsed[2].type, 'del');
  assert.equal(parsed[2].oldLineNumber, 19);
  assert.equal(parsed[2].newLineNumber, null);
  assert.equal(parsed[3].type, 'add');
  assert.equal(parsed[3].oldLineNumber, null);
  assert.equal(parsed[3].newLineNumber, 19);
  assert.equal(parsed[4].type, 'add');
  assert.equal(parsed[4].newLineNumber, 20);

  // Test fallback synthesis when a cached commit has empty hunks
  const legacyUnit = {
    ...TEST_PUSHED_STACK[0],
    hunks: [],
  };
  const resolved = resolveCommitRealHunks(legacyUnit);
  assert.equal(resolved.length, 2);
  assert.equal(resolved[0].filePath, 'src/db/schema.ts');
  assert.equal(isPlaceholderDiffSnippet(resolved[0].diffSnippet), false);

  // Test detectSyntaxLanguage and extractNavigableHunks
  const { detectSyntaxLanguage, extractNavigableHunks } = await import(
    './atomicEngine'
  );
  const { INITIAL_POLICY } = await import('./seedData');

  assert.equal(detectSyntaxLanguage('src/components/ReceiptSummary.tsx'), 'tsx');
  assert.equal(detectSyntaxLanguage('src/db/migrations/004_ledger_idx.sql'), 'sql');
  assert.equal(detectSyntaxLanguage('docs/antigravity-brainstorm-ledger.md'), 'markdown');
  assert.equal(detectSyntaxLanguage('src/payment/webhookHandler.ts'), 'typescript');

  const stagedSlices = sliceHunksIntoAtomicCommits(
    TEST_WORKING_TREE_HUNKS,
    INITIAL_POLICY
  );
  for (const unit of [...stagedSlices, ...TEST_PUSHED_STACK]) {
    const navHunks = extractNavigableHunks(resolveCommitRealHunks(unit));
    assert.ok(
      navHunks.length >= 2,
      `Expected at least 2 navigable hunks in ${unit.conventionalHeader}, got ${navHunks.length}`
    );
    assert.equal(navHunks[0].hunkIndex, 1);
    assert.equal(navHunks[1].hunkIndex, 2);
  }
});

test('resolveCommitRealHunks safely returns [] when unit is undefined or null', async () => {
  const { resolveCommitRealHunks } = await import('./atomicEngine');
  assert.deepEqual(resolveCommitRealHunks(undefined as any), []);
  assert.deepEqual(resolveCommitRealHunks(null as any), []);
});

test('formatHunkForClipboard and searchStackedCommitsAndHunks format diff patches and find commits or hunks across stacked PRs', async () => {
  const {
    extractNavigableHunks,
    formatHunkForClipboard,
    resolveCommitRealHunks,
    searchStackedCommitsAndHunks,
  } = await import('./atomicEngine');
  const { INITIAL_POLICY } = await import('./seedData');

  const stagedSlices = sliceHunksIntoAtomicCommits(
    TEST_WORKING_TREE_HUNKS,
    INITIAL_POLICY
  );
  const allUnits = [...stagedSlices, ...TEST_PUSHED_STACK];

  const firstUnit = allUnits[0];
  const firstNavHunk = extractNavigableHunks(resolveCommitRealHunks(firstUnit))[0];

  const clipboardText = formatHunkForClipboard(
    firstNavHunk,
    firstUnit.conventionalHeader
  );
  assert.ok(clipboardText.includes(`# Commit: ${firstUnit.conventionalHeader}`));
  assert.ok(clipboardText.includes(`diff --git a/${firstNavHunk.filePath} b/${firstNavHunk.filePath}`));
  assert.ok(clipboardText.includes('@@'));

  // Search by PR number (#142)
  const prMatches = searchStackedCommitsAndHunks(allUnits, '#142');
  assert.ok(prMatches.length >= 1);
  assert.equal(prMatches[0].prNumber, 142);

  // Search by specific code token inside a diff hunk (e.g. 'timingSafeEqual')
  const hunkCodeMatches = searchStackedCommitsAndHunks(
    allUnits,
    'timingSafeEqual'
  );
  assert.ok(hunkCodeMatches.length >= 1);
  assert.ok(
    hunkCodeMatches.some(
      (m) => m.kind === 'hunk' && m.filePath.includes('signatureCrypto.ts')
    )
  );

  // Empty query returns empty array
  assert.deepEqual(searchStackedCommitsAndHunks(allUnits, '   '), []);
});

test('resolveCommitCiCdStatus and scanStackForMergeConflicts compute CI/CD states and detect overlapping files across pending commits', async () => {
  const {
    resolveCommitCiCdStatus,
    scanStackForMergeConflicts,
  } = await import('./atomicEngine');
  const { INITIAL_POLICY } = await import('./seedData');

  const stagedSlices = sliceHunksIntoAtomicCommits(
    TEST_WORKING_TREE_HUNKS,
    INITIAL_POLICY
  );
  const allUnits = [...stagedSlices, ...TEST_PUSHED_STACK];

  // Verify all 3 CI/CD statuses ('passing', 'pending', 'failing') are represented across the stack
  const statuses = new Set(
    allUnits.map((u) => resolveCommitCiCdStatus(u, TEST_CONNECTED_GITHUB_CONFIG).status)
  );
  assert.equal(statuses.has('passing'), true);
  assert.equal(statuses.has('pending'), true);
  assert.equal(statuses.has('failing'), true);

  // Verify disconnected GitHub config returns pending
  const disconnectedReport = resolveCommitCiCdStatus(stagedSlices[0], {
    ...TEST_CONNECTED_GITHUB_CONFIG,
    connected: false,
  });
  assert.equal(disconnectedReport.status, 'pending');
  assert.equal(disconnectedReport.steps.length, 4);

  // Verify proactive merge conflict scanner detects overlapping src/types/payment.ts between Slice 1 and Slice 3
  const slice1ConflictReport = scanStackForMergeConflicts(
    stagedSlices[0],
    allUnits
  );
  assert.equal(slice1ConflictReport.hasConflicts, true);
  assert.equal(
    slice1ConflictReport.conflictingFilePaths.includes('src/types/payment.ts'),
    true
  );
  assert.ok(
    slice1ConflictReport.conflictsByFile['src/types/payment.ts'].length >= 1
  );
  assert.equal(
    slice1ConflictReport.conflictsByFile['src/types/payment.ts'][0].severity,
    'high'
  );
});

test('rebaseAndReorderPendingStack, sortStackBySemanticOrder, and buildStackDependencyGraph dynamically recompute parentBranch chains and DAG edges', async () => {
  const {
    buildStackDependencyGraph,
    rebaseAndReorderPendingStack,
    sortStackBySemanticOrder,
  } = await import('./atomicEngine');
  const { INITIAL_POLICY } = await import('./seedData');

  const initialStack = sliceHunksIntoAtomicCommits(
    TEST_WORKING_TREE_HUNKS,
    INITIAL_POLICY
  );
  assert.ok(initialStack.length >= 4);

  // Build initial dependency graph and verify clean topological order
  const initialDag = buildStackDependencyGraph(
    initialStack,
    INITIAL_POLICY.baseBranch
  );
  assert.equal(initialDag.nodes.length, initialStack.length);
  assert.equal(initialDag.orderWarningsCount, 0);
  assert.equal(
    initialDag.nodes[0].parentBranch,
    INITIAL_POLICY.baseBranch
  );
  assert.equal(
    initialDag.nodes[1].parentBranch,
    initialDag.nodes[0].branchName
  );
  // Slice 1 and Slice 3 share src/types/payment.ts so there must be a file_coupling edge
  assert.equal(
    initialDag.edges.some((e) => e.kind === 'file_coupling'),
    true
  );

  // Reorder: drag index 2 (fix(payment) which touches src/types/payment.ts) to index 0 (before refactor(payment))
  const fixSliceIdx = initialStack.findIndex((u) => u.type === 'fix');
  assert.ok(fixSliceIdx > 0);
  const reorderedStack = rebaseAndReorderPendingStack(
    initialStack,
    fixSliceIdx,
    0,
    INITIAL_POLICY
  );

  assert.equal(reorderedStack[0].id, initialStack[fixSliceIdx].id);
  // First commit now branches off main
  assert.equal(reorderedStack[0].parentBranch, INITIAL_POLICY.baseBranch);
  // Second commit now branches off the new first commit's branch
  assert.equal(reorderedStack[1].parentBranch, reorderedStack[0].branchName);

  // Dependency graph detects semantic order violation when fix(payment) precedes refactor(payment) on shared file src/types/payment.ts
  const reorderedDag = buildStackDependencyGraph(
    reorderedStack,
    INITIAL_POLICY.baseBranch
  );
  assert.ok(reorderedDag.orderWarningsCount >= 1);
  assert.ok(reorderedDag.nodes[0].orderWarning);
  assert.equal(
    reorderedDag.edges.some((e) => e.kind === 'order_violation'),
    true
  );

  // Auto-sort restores clean topological order (refactor -> feat -> fix -> test -> docs)
  const autoSorted = sortStackBySemanticOrder(reorderedStack, INITIAL_POLICY);
  const sortedDag = buildStackDependencyGraph(
    autoSorted,
    INITIAL_POLICY.baseBranch
  );
  assert.equal(sortedDag.orderWarningsCount, 0);
  assert.equal(autoSorted[0].type, 'refactor');
});
