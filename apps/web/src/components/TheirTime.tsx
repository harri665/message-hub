import { useEffect, useId, useMemo, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { api, type ThreadDetail } from '../api.ts';
import { findZones, theirTime, toNextMinute, zoneLabel } from '../theirTime.ts';
import { useThreadActions } from '../threadActions.ts';

/** The time in a zone, moving on with the clock (also after the device slept, or the tab was in the background). */
export function useTheirTime(timeZone: string | null | undefined) {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    if (!timeZone) return;
    let timer: number;
    const tick = () => {
      clearTimeout(timer);
      setNow(new Date());
      timer = window.setTimeout(tick, toNextMinute(Date.now()) + 20);
    };
    const shown = () => { if (!document.hidden) tick(); };
    tick();
    document.addEventListener('visibilitychange', shown);
    window.addEventListener('focus', tick);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', shown);
      window.removeEventListener('focus', tick);
    };
  }, [timeZone]);
  return useMemo(() => theirTime(timeZone, now), [timeZone, now]);
}

/** In the header of a one-to-one chat: "3:41 AM there (tomorrow)". Nothing without a zone. */
export function HeaderTime({ timeZone }: { timeZone: string | null | undefined }) {
  const t = useTheirTime(timeZone);
  if (!t) return null;
  return (
    <span className="their-time" title={`${t.full} (${zoneLabel(timeZone!)})`}>
      {t.time} there{t.day && <> <b>({t.day})</b></>}
    </span>
  );
}

/** The person's time zone in the details: set, change or clear it. */
export function TimeZoneSetting({ thread }: { thread: ThreadDetail }) {
  const actions = useThreadActions();
  const t = useTheirTime(thread.timeZone);
  const [picking, setPicking] = useState(false);
  const [busy, setBusy] = useState(false);
  const save = async (zone: string | null) => {
    setBusy(true);
    if (await actions.timeZone(thread.tid, zone)) setPicking(false);
    setBusy(false);
  };
  return (
    <>
      <h3 className="group-title">Time zone</h3>
      <div className="group">
        <div className="group-row">
          <span className="zone-now">
            {thread.timeZone ? zoneLabel(thread.timeZone) : 'Not set'}
            {t && <span className="value block">{t.full}{t.day && ` (${t.day})`}</span>}
          </span>
          <span className="zone-buttons">
            <button className="pill-btn" disabled={busy} aria-expanded={picking} onClick={() => setPicking((p) => !p)}>
              {picking ? 'Cancel' : thread.timeZone ? 'Change' : 'Set'}
            </button>
            {thread.timeZone && !picking && <button className="pill-btn" disabled={busy} onClick={() => save(null)}>Clear</button>}
          </span>
        </div>
        {picking && <ZonePicker current={thread.timeZone ?? null} busy={busy} onPick={save} onCancel={() => setPicking(false)} />}
      </div>
    </>
  );
}

function ZonePicker({ current, busy, onPick, onCancel }: { current: string | null; busy: boolean; onPick: (id: string) => void; onCancel: () => void }) {
  const id = useId();
  const [typed, setTyped] = useState('');
  const zones = useQuery({ queryKey: ['time-zones'], queryFn: api.timeZones, staleTime: 60 * 60_000 });
  const found = useMemo(() => findZones(zones.data ?? [], typed), [zones.data, typed]);
  const [active, setActive] = useState(0);
  const listRef = useRef<HTMLDivElement>(null);
  // Opens at the zone that is set; typing goes back to the best match.
  useEffect(() => setActive(typed ? 0 : Math.max(0, found.findIndex((z) => z.id === current))), [found, typed, current]);
  useEffect(() => {
    listRef.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' });
  }, [active, found]);
  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.nativeEvent.isComposing) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') setActive((a) => Math.max(0, Math.min(found.length - 1, a + (e.key === 'ArrowDown' ? 1 : -1))));
    else if (e.key === 'Enter') { if (found[active] && !busy) onPick(found[active].id); }
    // Only the picker closes, not the details around it.
    else if (e.key === 'Escape') onCancel();
    else return;
    e.preventDefault();
  };
  return (
    <div className="group-body zone-picker">
      <input
        className="field" autoFocus value={typed} onChange={(e) => setTyped(e.target.value)} onKeyDown={onKeyDown}
        placeholder="Search for a city or country" aria-label="Search time zones" autoComplete="off" spellCheck={false}
        role="combobox" aria-expanded aria-controls={`${id}-list`} aria-activedescendant={found[active] ? `${id}-${active}` : undefined}
      />
      <div ref={listRef} className="zone-list" id={`${id}-list`} role="listbox" aria-label="Time zones">
        {found.map((z, i) => (
          <div
            key={z.id} id={`${id}-${i}`} role="option" aria-selected={i === active} className="zone-row"
            onMouseDown={(e) => e.preventDefault()} onClick={() => !busy && onPick(z.id)}
          >
            <span>{zoneLabel(z.id)}<small>{z.name}</small></span>
            <span className="value">{z.offset}</span>
          </div>
        ))}
        {zones.isPending && <p className="list-note">Loading</p>}
        {zones.isError && <p className="list-note">Could not load the time zones. {zones.error.message}</p>}
        {zones.data && !found.length && <p className="list-note">No time zone matches. Try the nearest big city or the country.</p>}
      </div>
    </div>
  );
}
