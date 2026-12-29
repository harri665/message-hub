import assert from 'node:assert/strict';
import { test } from 'node:test';

// The hub's settings must be there to load its code; nothing here connects to anything.
for (const k of ['DATABASE_URL']) process.env[k] ??= 'test';
const { setTyping, updatePresence } = await import('./actions.js');

test('WhatsApp sees me online only while I type in a WhatsApp chat', async () => {
  const log: string[] = [];
  let reachable = false;
  const wa: any = {
    setPresence: async (on: boolean) => { log.push(on ? 'online' : 'offline'); return reachable; },
    setTyping: async (_: string, on: boolean) => { log.push(on ? 'typing' : 'stopped'); },
  };
  const bb: any = { setTyping: async (_: string, on: boolean) => { log.push(on ? 'apple typing' : 'apple stopped'); } };
  const conv = (id: number, network: string): any => ({ id, network, source_id: `${network}-${id}` });
  const took = async (f: () => Promise<unknown>) => { log.length = 0; await f(); return log.join(', '); };

  assert.equal(await took(() => updatePresence(wa)), 'offline'); // after a restart, even if nothing changed here
  reachable = true;
  assert.equal(await took(() => updatePresence(wa)), 'offline'); // WhatsApp wasn't reachable: told again
  assert.equal(await took(() => updatePresence(wa)), '');
  assert.equal(await took(() => setTyping(bb, wa, conv(1, 'apple'), true)), 'apple typing');
  assert.equal(await took(() => setTyping(bb, wa, conv(2, 'whatsapp'), true)), 'online, typing');
  assert.equal(await took(() => setTyping(bb, wa, conv(2, 'whatsapp'), false)), 'stopped, offline');
  assert.equal(await took(() => setTyping(bb, wa, conv(1, 'apple'), false)), 'apple stopped');
});
