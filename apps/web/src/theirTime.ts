// What time it is for someone in another time zone, and finding a zone in the picker. No browser APIs, so the hub's
// tests can load it (apps/hub/test/timezones.test.ts).
import type { TimeZoneChoice } from './api.ts';

/** The calendar day of an instant in a zone (undefined: the device's own), as a day number. */
function dayIn(at: Date, timeZone?: string) {
  const parts = new Intl.DateTimeFormat('en-US', { timeZone, calendar: 'gregory', numberingSystem: 'latn', year: 'numeric', month: 'numeric', day: 'numeric' }).formatToParts(at);
  const n = (type: string) => Number(parts.find((p) => p.type === type)?.value);
  return Date.UTC(n('year'), n('month') - 1, n('day')) / 86_400_000;
}

export interface TheirTime {
  /** "3:41 AM" */
  time: string;
  /** Empty when it is the same day for them, otherwise "tomorrow", "yesterday" or (at the far ends of the date line) a weekday. */
  day: string;
  /** "Tuesday, December 29 at 3:41 AM" */
  full: string;
}

/** The time in someone's zone, or null when there is none (or this browser doesn't know it). `mine` is the zone to compare days with. */
export function theirTime(timeZone: string | null | undefined, now = new Date(), mine?: string, locale?: string): TheirTime | null {
  if (!timeZone) return null;
  try {
    const ahead = dayIn(now, timeZone) - dayIn(now, mine);
    const weekday = new Intl.DateTimeFormat(locale, { timeZone, weekday: 'long' }).format(now);
    const time = new Intl.DateTimeFormat(locale, { timeZone, hour: 'numeric', minute: '2-digit' }).format(now);
    const date = new Intl.DateTimeFormat(locale, { timeZone, month: 'long', day: 'numeric' }).format(now);
    return { time, day: ahead === 0 ? '' : ahead === 1 ? 'tomorrow' : ahead === -1 ? 'yesterday' : weekday, full: `${weekday}, ${date} at ${time}` };
  } catch {
    return null;
  }
}

/** Milliseconds until the clock shows another minute (every zone in use is a whole number of minutes from UTC). */
export const toNextMinute = (now: number) => 60_000 - (now % 60_000);

export const zoneLabel = (id: string) => id.replaceAll('_', ' ');

/**
 * The zones that match every word typed, by place, country, name ("eastern time") or offset. Whole words of a place or
 * country come first, then the starts of words, so "india" finds India before Indiana and "tok" finds Tokyo before
 * Vostok. The desktop app's TimeZonePicker.qml does the same.
 */
export function findZones(zones: TimeZoneChoice[], typed: string): TimeZoneChoice[] {
  const words = typed.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().split(/[\s_/,]+/).filter(Boolean);
  if (!words.length) return zones;
  const tiers: TimeZoneChoice[][] = [[], [], []];
  for (const z of zones) {
    const places = z.search.split(' ');
    const all = `${z.search} ${z.name} ${z.offset}`.toLowerCase();
    if (words.every((w) => places.includes(w))) tiers[0].push(z);
    else if (words.every((w) => places.some((x) => x.startsWith(w)))) tiers[1].push(z);
    else if (words.every((w) => all.includes(w))) tiers[2].push(z);
  }
  return tiers.flat();
}
