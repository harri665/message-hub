// Time zones of people. The database part needs a throwaway Postgres (see photos-db.test.ts) and is skipped without one.
import assert from 'node:assert/strict';
import { test } from 'node:test';
// The web app's clock has no tests of its own project, and nothing in this file needs a browser.
import { findZones, theirTime, toNextMinute } from '../../web/src/theirTime.ts';

const url = process.env.TEST_DATABASE_URL;
const mine = new URL(url ?? 'postgres://nobody@127.0.0.1:1/x');
if (url) mine.pathname = '/timezones_test';
// Set before the hub's code loads; it connects only when asked something.
process.env.DATABASE_URL = mine.href;
process.env.MIGRATIONS_DIR = new URL('../migrations', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1');
const { parseTimeZone, setTimeZone, personTimeZone, timeZoneChoices } = await import('../src/timezones.ts');

test('only IANA zones are accepted', () => {
  assert.equal(parseTimeZone('Europe/London'), 'Europe/London');
  assert.equal(parseTimeZone('EUROPE/LONDON'), 'Europe/London');
  assert.equal(parseTimeZone('Asia/Kolkata'), 'Asia/Kolkata', 'the current name is kept, not turned into Asia/Calcutta');
  assert.equal(parseTimeZone('America/Argentina/Buenos_Aires'), 'America/Argentina/Buenos_Aires');
  assert.equal(parseTimeZone('UTC'), 'UTC');
  assert.equal(parseTimeZone(null), null);
  assert.equal(parseTimeZone(''), null);
  for (const bad of ['Europe/Atlantis', 'London', '+02:00', '-0700', 'GMT+2', ' Europe/London', "Europe/London'; --", 'A'.repeat(100), 5, true, {}, ['UTC']]) {
    assert.throws(() => parseTimeZone(bad), { statusCode: 400 }, String(bad));
  }
});

test('the picker lists zones that can be saved, under their current names, and finds them', () => {
  const zones = timeZoneChoices(new Date('2026-07-01T12:00:00Z'));
  assert.ok(zones.length > 400);
  assert.equal(new Set(zones.map((z) => z.id)).size, zones.length);
  for (const z of zones) assert.equal(parseTimeZone(z.id), z.id);
  const first = (s: string) => findZones(zones, s)[0]?.id;
  assert.equal(first('london'), 'Europe/London');
  assert.equal(first('new york'), 'America/New_York');
  assert.equal(first('  são PAULO'), 'America/Sao_Paulo');
  assert.equal(first('america/los_angeles'), 'America/Los_Angeles');
  assert.equal(first('kiev'), 'Europe/Kyiv');
  assert.equal(first('india'), 'Asia/Kolkata', 'not Indiana');
  assert.equal(first('germany'), 'Europe/Berlin');
  assert.equal(first('tok'), 'Asia/Tokyo');
  assert.ok(findZones(zones, 'eastern time').some((z) => z.id === 'America/New_York'));
  assert.ok(findZones(zones, 'gmt+5:30').some((z) => z.id === 'Asia/Kolkata'));
  assert.deepEqual(findZones(zones, 'nowhere at all'), []);
  assert.equal(findZones(zones, ' ').length, zones.length);
  assert.equal(zones.find((z) => z.id === 'Europe/London')!.offset, 'GMT+1');
});

const at = (iso: string, theirs: string, me = 'America/Denver') => {
  // Newer ICU puts a narrow no-break space before AM and PM.
  const t = theirTime(theirs, new Date(iso), me, 'en-US')!;
  return [t.time.replace(/\s/g, ' '), t.day].filter(Boolean).join(' ');
};

test('their time follows daylight saving, theirs and mine', () => {
  // London: clocks went forward on 29 March 2026 at 01:00 UTC and back on 25 October 2026 at 01:00 UTC.
  assert.equal(at('2026-03-29T00:59:00Z', 'Europe/London', 'UTC'), '12:59 AM');
  assert.equal(at('2026-03-29T01:00:00Z', 'Europe/London', 'UTC'), '2:00 AM');
  assert.equal(at('2026-10-25T00:59:00Z', 'Europe/London', 'UTC'), '1:59 AM');
  assert.equal(at('2026-10-25T01:00:00Z', 'Europe/London', 'UTC'), '1:00 AM');
  // Between the US change (8 March) and the European one, noon in Denver is 6 PM in London instead of 7 PM.
  assert.equal(at('2026-03-01T19:00:00Z', 'Europe/London'), '7:00 PM');
  assert.equal(at('2026-03-15T18:00:00Z', 'Europe/London'), '6:00 PM');
  assert.equal(at('2026-04-15T18:00:00Z', 'Europe/London'), '7:00 PM');
  // No daylight saving in Phoenix, and a half-hour zone.
  assert.equal(at('2026-07-01T18:00:00Z', 'America/Phoenix'), '11:00 AM');
  assert.equal(at('2026-07-01T06:00:00Z', 'Asia/Kolkata', 'UTC'), '11:30 AM');
});

test('a different day for them is said', () => {
  assert.equal(at('2026-12-28T21:00:00Z', 'Asia/Tokyo'), '6:00 AM tomorrow');
  assert.equal(at('2026-12-28T14:59:00Z', 'Asia/Tokyo'), '11:59 PM');
  assert.equal(at('2026-12-28T15:00:00Z', 'Asia/Tokyo'), '12:00 AM tomorrow');
  assert.equal(at('2026-12-28T21:00:00Z', 'America/Denver', 'Asia/Tokyo'), '2:00 PM yesterday');
  // Across the end of a month and a year, and on the day the clocks change.
  assert.equal(at('2027-01-01T05:00:00Z', 'Europe/London'), '5:00 AM tomorrow');
  assert.equal(at('2028-02-29T06:30:00Z', 'Europe/London'), '6:30 AM tomorrow');
  assert.equal(at('2026-03-08T07:30:00Z', 'Asia/Tokyo'), '4:30 PM');
  // Two days apart, at the ends of the date line.
  assert.equal(at('2026-12-28T10:30:00Z', 'Pacific/Kiritimati', 'Pacific/Pago_Pago'), '12:30 AM Tuesday');
});

test('nothing shows without a zone, and the clock moves on the minute', () => {
  for (const none of [null, undefined, '', 'Not/AZone']) assert.equal(theirTime(none), null);
  assert.equal(toNextMinute(+new Date('2026-12-28T21:00:00.000Z')), 60_000);
  assert.equal(toNextMinute(+new Date('2026-12-28T21:00:59.750Z')), 250);
});

test('a zone is saved on the person, for all their chats, and cleared', { skip: !url }, async () => {
  const { default: pg } = await import('pg');
  const admin = new pg.Client({ connectionString: url });
  await admin.connect();
  await admin.query('drop database if exists timezones_test');
  await admin.query('create database timezones_test');
  await admin.end();
  const { q, migrate, pool } = await import('../src/db.ts');
  const { addMember, bus, upsertConversation, upsertHandle } = await import('../src/store.ts');
  await migrate(() => {});

  const chat = async (network: 'apple' | 'whatsapp', sourceId: string, isGroup: boolean, ...addresses: string[]) => {
    const id = await upsertConversation(network, { sourceId, isGroup });
    for (const address of addresses) await addMember(id, await upsertHandle(network, { address }));
    return id;
  };
  const sms = await chat('apple', 'iMessage;-;+15550001111', false, '+15550001111');
  const wa = await chat('whatsapp', '15550001111@s.whatsapp.net', false, '+15550001111');
  await chat('apple', 'iMessage;-;+15550002222', false, '+15550002222');
  const group = await chat('whatsapp', '1@g.us', true, '+15550001111', '+15550002222');
  const tidOf = async (id: number) => (await q('select tid from conversation_thread where conversation_id = $1', [id]))[0].tid as string;
  const tid = await tidOf(sms);
  assert.equal(await tidOf(wa), tid, 'both chats are one person');
  const person = Number(tid.slice(1));
  const all = async () => (await q('select time_zone from person order by id')).map((r) => r.time_zone);

  const events: number[] = [];
  bus.on('live', (ev) => { if (ev.type === 'conversation-updated') events.push(ev.conversationId); });
  assert.equal(await personTimeZone(person), null);
  assert.equal(await setTimeZone(tid, 'Europe/London'), 'Europe/London');
  assert.deepEqual(await all(), ['Europe/London', null], 'nobody else gets it');
  assert.deepEqual(events.sort(), [sms, wa].sort(), 'other clients hear about it');
  assert.equal(await setTimeZone(tid, 'Asia/Tokyo'), 'Asia/Tokyo');

  // A refused change leaves the zone alone.
  await assert.rejects(setTimeZone(tid, 'Mars/Olympus'), { statusCode: 400 });
  await assert.rejects(setTimeZone(tid, undefined), { statusCode: 400 });
  await assert.rejects(setTimeZone(`c${group}`, 'Asia/Tokyo'), { statusCode: 400 });
  await assert.rejects(setTimeZone('p999999', 'Asia/Tokyo'), { statusCode: 404 });
  assert.equal(await personTimeZone(person), 'Asia/Tokyo');

  assert.equal(await setTimeZone(tid, null), null);
  assert.deepEqual(await all(), [null, null]);
  await pool.end();
});
