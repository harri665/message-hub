// Needs a throwaway Postgres with pgvector: TEST_DATABASE_URL=postgres://... npm test. Skipped otherwise.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

const url = process.env.TEST_DATABASE_URL;

test('old WhatsApp photos are described through the phone, and wait when it does not answer', { skip: !url }, async () => {
  // Its own database, since test files run at the same time.
  const { default: pg } = await import('pg');
  const admin = new pg.Client({ connectionString: url });
  await admin.connect();
  await admin.query('drop database if exists photos_test');
  await admin.query('create database photos_test');
  await admin.end();
  const mine = new URL(url!);
  mine.pathname = '/photos_test';
  const migrations = new URL('../migrations', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1');
  Object.assign(process.env, {
    DATABASE_URL: mine.href, MIGRATIONS_DIR: migrations, ATTACHMENTS_DIR: await fs.mkdtemp(path.join(os.tmpdir(), 'photos-')),
    WA_CONNECTOR_URL: 'http://wa.test', INTERNAL_SECRET: 'x', CF_ACCOUNT_ID: 'acc', CF_API_TOKEN: 'tok',
  });
  const { q, q1, migrate, pool } = await import('../src/db.ts');
  const { describePhotos } = await import('../src/ai/photos.ts');
  const { WhatsApp } = await import('../src/sources/whatsapp.ts');
  const sharp = (await import('sharp')).default;
  await migrate(() => {});

  const log: any = { debug() {}, info() {}, warn() {}, error() {} };
  const conv = (await q1<{ id: number }>(`insert into conversation (network, source_id, is_group) values ('whatsapp', '1@g.us', true) returning id`))!.id;
  const sender = (await q1<{ id: number }>(`insert into handle (network, address) values ('whatsapp', '+15550001111') returning id`))!.id;
  const photo = async (id: string, days: number, state: string | null = null, filename = 'image.jpg') => {
    const m = await q1<{ id: number }>(
      `insert into message (conversation_id, service, source_id, sender_handle_id, from_me, sent_at)
       values ($1, 'whatsapp', $2, $3, false, now() - make_interval(days => $4)) returning id`,
      [conv, id, sender, days],
    );
    await q(
      `insert into attachment (message_id, source_id, mime, filename, description_state, description_tries) values ($1, $2, 'image/jpeg', $3, $4, $5)`,
      [m!.id, id, filename, state, state ? 3 : 0],
    );
  };
  const state = async (id: string) => {
    const a = await q1('select description_state as state, description_tries as tries, description from attachment where source_id = $1', [id]);
    return [a!.state, a!.tries, a!.description];
  };
  await photo('GIVEN-UP', 60, 'skipped');
  await photo('GONE', 61);
  await photo('OFFLINE', 62);
  await photo('AFTER', 63);

  // The migration gives photos that were given up on another chance.
  await q(await fs.readFile(path.join(migrations, '013_retry_whatsapp_photos.sql'), 'utf8'));
  assert.deepEqual(await state('GIVEN-UP'), [null, 0, null]);

  const jpeg = await sharp({ create: { width: 200, height: 200, channels: 3, background: '#336699' } }).jpeg().toBuffer();
  const asked: URLSearchParams[] = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (async (input: any) => {
    const u = new URL(String(input));
    if (u.host === 'wa.test') {
      asked.push(u.searchParams);
      const id = u.searchParams.get('id');
      if (id === 'GONE') return Response.json({ error: 'gone' }, { status: 410 });
      if (id === 'OFFLINE') return Response.json({ error: 'no answer' }, { status: 504 });
      return new Response(new Uint8Array(jpeg), { headers: { 'content-type': 'image/jpeg' } });
    }
    if (u.pathname.endsWith('/graphql')) return Response.json({ data: { viewer: { accounts: [] } } });
    return Response.json({ choices: [{ message: { content: 'A blue square.' } }], usage: { prompt_tokens: 10, completion_tokens: 5 } });
  }) as typeof fetch;
  try {
    await describePhotos({} as any, new WhatsApp(log), log);
  } finally {
    globalThis.fetch = realFetch;
  }

  assert.deepEqual(await state('GIVEN-UP'), ['ok', 0, 'A blue square.']);
  assert.deepEqual((await state('GONE'))[0], 'skipped', 'not on the phone either: given up on at once');
  assert.deepEqual(await state('OFFLINE'), ['error', 0, null], 'an unanswered request is not counted against the photo');
  assert.deepEqual(await state('AFTER'), [null, 0, null], 'the phone is left alone after it did not answer');
  assert.deepEqual(asked.map((p) => p.get('id')), ['GIVEN-UP', 'GONE', 'OFFLINE']);
  assert.deepEqual(Object.fromEntries(asked[0]), { chat: '1@g.us', id: 'GIVEN-UP', sender: '+15550001111', fromMe: 'false', background: 'true' });
  await pool.end();
});
