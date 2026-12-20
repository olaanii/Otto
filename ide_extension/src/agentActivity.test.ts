import { describe, it } from 'node:test';
import * as assert from 'node:assert/strict';
import { clearAgentActivityOnDeactivate } from './agentActivity';

describe('clearAgentActivityOnDeactivate', () => {
  it('clears active files for the last workspace without disconnecting the editor', async () => {
    const reported: unknown[] = [];
    await clearAgentActivityOnDeactivate(
      {
        async reportAgentActivity(params) {
          reported.push(params);
          return { ok: true };
        },
      },
      'C:\\work\\otto',
    );

    assert.deepEqual(reported, [
      {
        agentId: 'vscode',
        workspacePath: 'C:\\work\\otto',
        activeFiles: [],
        status: 'idle',
      },
    ]);
  });

  it('does not report activity when no workspace was observed', async () => {
    let calls = 0;
    await clearAgentActivityOnDeactivate(
      {
        async reportAgentActivity() {
          calls++;
          return { ok: true };
        },
      },
      null,
    );
    assert.equal(calls, 0);
  });

  it('does not prevent extension shutdown when the daemon is offline', async () => {
    await assert.doesNotReject(
      clearAgentActivityOnDeactivate(
        {
          async reportAgentActivity() {
            throw new Error('daemon offline');
          },
        },
        'C:\\work\\otto',
      ),
    );
  });
});
