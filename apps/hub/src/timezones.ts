// The time zone the user set for a person: checking it, saving it, and the list the apps' pickers show.
import { q, q1 } from './db.js';
import { threadConversations } from './queries.js';
import { emitLive } from './store.js';

const fail = (statusCode: number, message: string) => Object.assign(new Error(message), { statusCode });

/** Node still lists these zones by the names they had before IANA renamed them. The old name stays searchable. */
const RENAMED: Record<string, string> = {
  'Africa/Asmera': 'Africa/Asmara',
  'America/Buenos_Aires': 'America/Argentina/Buenos_Aires',
  'America/Catamarca': 'America/Argentina/Catamarca',
  'America/Coral_Harbour': 'America/Atikokan',
  'America/Cordoba': 'America/Argentina/Cordoba',
  'America/Godthab': 'America/Nuuk',
  'America/Indianapolis': 'America/Indiana/Indianapolis',
  'America/Jujuy': 'America/Argentina/Jujuy',
  'America/Louisville': 'America/Kentucky/Louisville',
  'America/Mendoza': 'America/Argentina/Mendoza',
  'Asia/Calcutta': 'Asia/Kolkata',
  'Asia/Katmandu': 'Asia/Kathmandu',
  'Asia/Rangoon': 'Asia/Yangon',
  'Asia/Saigon': 'Asia/Ho_Chi_Minh',
  'Atlantic/Faeroe': 'Atlantic/Faroe',
  'Europe/Kiev': 'Europe/Kyiv',
  'Pacific/Enderbury': 'Pacific/Kanton',
  'Pacific/Ponape': 'Pacific/Pohnpei',
  'Pacific/Truk': 'Pacific/Chuuk',
};

/**
 * The zone to save: an IANA name such as Europe/London, or null to clear it. Fixed offsets ("+02:00") are refused,
 * because they would be wrong for half the year wherever clocks change.
 */
export function parseTimeZone(v: unknown): string | null {
  if (v === null || v === '') return null;
  const bad = () => fail(400, 'Pick a time zone from the list, like Europe/London.');
  if (typeof v !== 'string' || v.length > 64 || !/^[A-Z][\w+-]*(\/[\w+-]+)*$/.test(v)) throw bad();
  try {
    const known = new Intl.DateTimeFormat('en-US', { timeZone: v }).resolvedOptions().timeZone;
    // Fixes the capitals, but keeps a newer name (Asia/Kolkata) that Node knows by its old one (Asia/Calcutta).
    return known.toLowerCase() === v.toLowerCase() ? known : v;
  } catch {
    throw bad();
  }
}

/** Saves (or with null clears) the time zone of the person a thread is with, for all their chats. */
export async function setTimeZone(tid: string, value: unknown): Promise<string | null> {
  const convs = await threadConversations(tid);
  if (!convs.length) throw fail(404, 'thread not found');
  if (!tid.startsWith('p')) throw fail(400, 'Only a person can have a time zone, not a group.');
  if (value === undefined) throw fail(400, 'timeZone is required (null clears it)');
  const zone = parseTimeZone(value);
  await q('update person set time_zone = $2 where id = $1', [Number(tid.slice(1)), zone]);
  for (const c of convs) emitLive({ type: 'conversation-updated', conversationId: c.id });
  return zone;
}

export async function personTimeZone(personId: number): Promise<string | null> {
  return (await q1<{ time_zone: string | null }>('select time_zone from person where id = $1', [personId]))?.time_zone ?? null;
}

export interface TimeZoneChoice {
  id: string;
  /** Country and the zone's everyday name: "Germany, Central European Time". */
  name: string;
  /** Offset right now: "GMT+9". */
  offset: string;
  /** The places a search can match (the zone's names and countries), in lower case without accents. */
  search: string;
}

/** zone -> countries that use it, from the time zones Node knows for each country code. */
function countries(): Map<string, string[]> {
  const out = new Map<string, string[]>();
  const names = new Intl.DisplayNames('en', { type: 'region', fallback: 'none' });
  const AZ = [...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'];
  for (const code of AZ.flatMap((a) => AZ.map((b) => a + b))) {
    const name = names.of(code);
    if (!name) continue;
    const locale = new Intl.Locale(`und-${code}`) as Intl.Locale & { getTimeZones?: () => string[]; timeZones?: string[] };
    for (const z of locale.getTimeZones?.() ?? locale.timeZones ?? []) {
      const list = out.get(z) ?? [];
      if (!list.includes(name)) out.set(z, [...list, name]);
    }
  }
  return out;
}

const zoneName = (timeZone: string, timeZoneName: 'longGeneric' | 'shortOffset', at: Date) =>
  new Intl.DateTimeFormat('en-US', { timeZone, timeZoneName }).formatToParts(at).find((p) => p.type === 'timeZoneName')?.value ?? '';

let list: { hour: number; zones: TimeZoneChoice[] } | null = null;

/** Every zone the pickers offer. Kept for the hour, since only the offsets ever change. */
export function timeZoneChoices(now = new Date()): TimeZoneChoice[] {
  const hour = Math.floor(+now / 3_600_000);
  if (list?.hour === hour) return list.zones;
  const where = countries();
  const zones = [...new Set([...Intl.supportedValuesOf('timeZone'), 'UTC'])].map((old) => {
    const id = RENAMED[old] ?? old;
    const country = where.get(old) ?? where.get(id) ?? [];
    const general = id === 'UTC' ? 'Coordinated Universal Time' : zoneName(old, 'longGeneric', now);
    const offset = zoneName(old, 'shortOffset', now);
    const search = [...new Set([id, old, ...country])].join(' ')
      .normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[_/]/g, ' ');
    // "India Standard Time" already says the country.
    const name = !country[0] || general.includes(country[0]) ? general : `${country[0]}, ${general}`;
    return { id, name, offset, search };
  });
  zones.sort((a, b) => a.id.localeCompare(b.id));
  list = { hour, zones };
  return zones;
}
