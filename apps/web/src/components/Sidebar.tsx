import { useDeferredValue, useEffect, useMemo, useRef, useState } from 'react';
import { useInfiniteQuery, useQuery, useQueryClient } from '@tanstack/react-query';
import { api, SERVICE_LABEL, type MessagePage, type ThreadSummary } from '../api.ts';
import { listTime, serviceClass } from '../format.ts';
import { Avatar } from './Avatar.tsx';
import { Icon } from './Icon.tsx';
import { Highlight } from './Highlight.tsx';
import { AiSearch } from './AiSearch.tsx';
import { useAiEnabled } from '../aiStatus.ts';
import { useConnected } from '../live.ts';
import { useOutgoing, type Pending } from '../outgoing.ts';
import { useDrafts, useTyping } from '../stores.ts';
import { useThreadActions } from '../threadActions.ts';
import { Menu } from './Menu.tsx';
import { useAllScheduled } from './ScheduledSheet.tsx';
import { useLongPress } from '../longPress.ts';
import { allOperators, complete, freeText, type Completion, type Suggestion } from '../searchSuggest.ts';

type Filter = 'all' | 'unread' | 'apple' | 'whatsapp';
const FILTERS: { key: Filter; label: string }[] = [
  { key: 'all', label: 'All' },
  { key: 'unread', label: 'Unread' },
  { key: 'apple', label: 'iMessage' },
  { key: 'whatsapp', label: 'WhatsApp' },
];

function mutedLabel(until: string | null) {
  if (!until || !Number.isFinite(Date.parse(until)) || new Date(until).getFullYear() > 9000) return 'Muted';
  return `Muted until ${new Date(until).toLocaleString([], { weekday: 'short', hour: 'numeric', minute: '2-digit' })}`;
}

/** "Leo" for "Leo Park"; a phone number stays whole. */
const shortName = (name: string) => (/^\p{L}/u.test(name) ? name.split(' ')[0] : name);

function preview(t: ThreadSummary) {
  if (t.last_unsent) return 'Message unsent';
  const body = t.last_body ?? (t.last_has_attachment ? 'Attachment' : '');
  if (t.last_kind === 'system') return `${t.last_sender_name ?? 'Someone'} ${body}`;
  if (t.last_from_me) return `You: ${body}`;
  if (t.is_group && t.last_sender_name) return `${shortName(t.last_sender_name)}: ${body}`;
  return body;
}

/** A message that failed to send comes first. Then typing beats a draft, and a draft beats the last message, as in Messages and WhatsApp. */
function RowPreview({ t, typing, draft, unsent }: { t: ThreadSummary; typing: boolean; draft?: string; unsent?: Pending[] }) {
  const failed = unsent?.find((p) => p.status === 'failed');
  if (failed) return <span className="thread-preview"><span className="draft-tag">Not sent:</span> {failed.text ?? failed.file?.name ?? 'Attachment'}</span>;
  if (typing) return <span className="thread-preview typing-text">typing...</span>;
  if (draft?.trim()) {
    return (
      <span className="thread-preview">
        <span className="draft-tag">Draft:</span> {draft.trim().replace(/\s+/g, ' ')}
      </span>
    );
  }
  return <span className="thread-preview">{preview(t)}</span>;
}

const SEARCH_PAGE = 40;

export function Sidebar({ activeTid, composing, onOpen, onNew, onSettings, onScheduled }: {
  activeTid: string | null;
  composing: boolean;
  onOpen: (tid: string, messageId?: number) => void;
  onNew: () => void;
  onSettings: () => void;
  onScheduled: () => void;
}) {
  const qc = useQueryClient();
  const drafts = useDrafts();
  const typing = useTyping();
  // The inbox, or the archived list (opened from the Archived row; the back button returns).
  const [showArchived, setShowArchived] = useState(false);
  const threads = useQuery({ queryKey: ['threads', showArchived ? 'archived' : 'inbox'], queryFn: () => api.threads(showArchived), refetchInterval: 60_000 });
  const archivedInfo = useQuery({ queryKey: ['threads', 'archived-summary'], queryFn: api.archivedSummary, refetchInterval: 60_000 });
  const archivedCount = archivedInfo.data?.archivedCount ?? 0;
  const archivedUnread = archivedInfo.data?.archivedUnread ?? 0;
  const [menu, setMenu] = useState<{ t: ThreadSummary; at: { x: number; y: number }; muting?: boolean } | null>(null);
  const actions = useThreadActions();
  const outgoing = useOutgoing();
  const scheduledCount = useAllScheduled().data?.length ?? 0;
  const online = useConnected();
  // Pointing at a conversation starts loading it, so it's usually ready by the time it's clicked.
  const prefetch = (tid: string) => {
    qc.prefetchQuery({ queryKey: ['thread', tid], queryFn: () => api.thread(tid) });
    qc.prefetchInfiniteQuery({
      queryKey: ['messages', tid, 'latest'],
      queryFn: ({ pageParam }: { pageParam: MessagePage }) => api.messages(tid, pageParam),
      initialPageParam: {} as MessagePage,
      // Same paging rule as the conversation view (only the first page is fetched here).
      getNextPageParam: (last: { sent_at: string }[]) => (last.length < 60 ? undefined : { before: last[0].sent_at }),
    });
  };
  const status = useQuery({ queryKey: ['status'], queryFn: api.status, refetchInterval: 30_000 });
  const aiEnabled = useAiEnabled();
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<Filter>('all');
  const searchRef = useRef<HTMLInputElement>(null);
  // Suggestions for "from:", "has:" and the other filters, shown under the box while it has focus.
  const [caret, setCaret] = useState(0);
  const [focused, setFocused] = useState(false);
  const [dismissed, setDismissed] = useState(false);
  const [active, setActive] = useState(0);
  const completion: Completion | null = useMemo(
    () => (!focused || dismissed ? null : query ? complete(query, caret, threads.data ?? []) : allOperators()),
    [focused, dismissed, query, caret, threads.data],
  );
  const choices = completion?.items.filter((i) => !i.info) ?? [];
  useEffect(() => setActive(0), [completion?.start, completion?.items.length, query]);
  const apply = (item: Suggestion) => {
    if (!completion) return;
    const next = query.slice(0, completion.start) + item.insert + query.slice(completion.end);
    const at = completion.start + item.insert.length;
    setQuery(next);
    setCaret(at);
    setDismissed(false);
    requestAnimationFrame(() => searchRef.current?.setSelectionRange(at, at));
  };
  const deferred = useDeferredValue(query.trim());
  const searchService = filter === 'apple' || filter === 'whatsapp' ? filter : '';
  const search = useInfiniteQuery({
    queryKey: ['search', deferred, searchService],
    queryFn: ({ pageParam }) => api.search(deferred, { service: searchService, limit: SEARCH_PAGE, offset: pageParam }),
    initialPageParam: 0,
    getNextPageParam: (last, all) => (last.length < SEARCH_PAGE ? undefined : all.length * SEARCH_PAGE),
    enabled: deferred.length >= 2,
  });
  const hits = useMemo(() => search.data?.pages.flat() ?? [], [search.data]);

  // Ctrl/Cmd+K jumps to search from anywhere.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        searchRef.current?.focus();
        searchRef.current?.select();
      }
      // Ctrl/Cmd+Alt+N: new message (plain Ctrl+N belongs to the browser).
      if ((e.ctrlKey || e.metaKey) && e.altKey && e.key.toLowerCase() === 'n') {
        e.preventDefault();
        onNew();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onNew]);

  const filtered = useMemo(() => {
    let list = threads.data ?? [];
    if (filter === 'unread') list = list.filter((t) => t.unread > 0);
    else if (filter !== 'all') list = list.filter((t) => t.networks.includes(filter));
    if (deferred) {
      // "from: mom pizza" narrows the people list by "pizza" only, and by nothing but the words when there are none.
      const { text, hasFilters } = freeText(deferred);
      if (hasFilters && !text) return [];
      const needle = text.toLowerCase();
      list = list.filter((t) => t.title.toLowerCase().includes(needle));
    }
    return list;
  }, [threads.data, filter, deferred]);

  // Alt+Up and Alt+Down walk through the list as it is shown.
  const step = useRef<(by: number) => void>(() => {});
  step.current = (by) => {
    const at = filtered.findIndex((t) => t.tid === activeTid);
    const next = at < 0 ? filtered[0] : filtered[at + by];
    if (next) onOpen(next.tid);
  };
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || (e.key !== 'ArrowUp' && e.key !== 'ArrowDown')) return;
      if (document.querySelector('[aria-modal="true"]')) return;
      e.preventDefault();
      step.current(e.key === 'ArrowUp' ? -1 : 1);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);
  // The open conversation stays in view in the list.
  const listRef = useRef<HTMLElement>(null);
  useEffect(() => {
    listRef.current?.querySelector('[aria-current="page"]')?.scrollIntoView({ block: 'nearest' });
  }, [activeTid]);

  const s = status.data;
  let banner: { text: string; warn: boolean } | null = null;
  if (s?.bluebubbles.importing) banner = { text: 'Importing your iMessage history. This can take a while.', warn: false };
  else if (s) {
    const problems: string[] = [];
    if (!s.bluebubbles.configured) problems.push('iMessage is not connected');
    else if (!s.bluebubbles.connected) problems.push('iMessage is offline');
    if (s.whatsapp.configured && !s.whatsapp.loggedIn) problems.push('WhatsApp is not linked');
    else if (s.whatsapp.configured && !s.whatsapp.connected) problems.push('WhatsApp is offline');
    if (problems.length) banner = { text: `${problems.join('. ')}. Open Settings to fix it.`, warn: true };
  }

  return (
    <aside className="sidebar">
      <header className="sidebar-head">
        {showArchived ? (
          <button className="icon-btn" onClick={() => setShowArchived(false)} aria-label="Back to all conversations" title="Back"><Icon name="back" /></button>
        ) : null}
        <h1>{showArchived ? 'Archived' : 'Messages'}</h1>
        <div className="sidebar-actions">
          <button className="icon-btn" onClick={onNew} aria-pressed={composing} aria-label="New message" title="New message (Ctrl+Alt+N)"><Icon name="plus" size={20} /></button>
          <button className="icon-btn" onClick={onSettings} aria-label="Settings" title="Settings"><Icon name="gear" size={19} /></button>
        </div>
      </header>
      <div className="sidebar-tools">
        <div className="search-wrap">
        <Icon name="search" size={15} />
        <input
          ref={searchRef}
          className="search-field"
          type="search"
          placeholder="Search people and messages"
          title="Search (Ctrl+K)"
          value={query}
          onChange={(e) => { setQuery(e.target.value); setCaret(e.target.selectionStart ?? e.target.value.length); setDismissed(false); }}
          onSelect={(e) => setCaret(e.currentTarget.selectionStart ?? 0)}
          onFocus={() => { setFocused(true); setDismissed(false); }}
          onBlur={() => setFocused(false)}
          onKeyDown={(e) => {
            if (completion && choices.length && !e.nativeEvent.isComposing) {
              if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
                e.preventDefault();
                setActive((i) => (i + (e.key === 'ArrowDown' ? 1 : -1) + choices.length) % choices.length);
                return;
              }
              if (e.key === 'Enter' || e.key === 'Tab') {
                e.preventDefault();
                apply(choices[active] ?? choices[0]);
                return;
              }
              if (e.key === 'Escape') {
                e.preventDefault();
                setDismissed(true);
                return;
              }
            }
            if (e.key === 'Escape') setQuery('');
          }}
          role="combobox"
          aria-expanded={!!completion}
          aria-autocomplete="list"
          aria-controls="search-suggestions"
          aria-label="Search people and messages"
          autoComplete="off"
        />
        {completion && (
          <ul id="search-suggestions" className="search-suggest glass" role="listbox">
            {completion.items.map((item) => {
              const idx = choices.indexOf(item);
              return (
                <li
                  key={item.label + item.insert}
                  role={item.info ? undefined : 'option'}
                  aria-selected={idx === active}
                  className={`${item.info ? 'info' : ''} ${idx === active ? 'active' : ''}`}
                  onMouseDown={(e) => { e.preventDefault(); if (!item.info) apply(item); }}
                  onMouseEnter={() => idx >= 0 && setActive(idx)}
                >
                  <span className="suggest-label">{item.label}</span>
                  {item.hint && <span className="suggest-hint">{item.hint}</span>}
                </li>
              );
            })}
          </ul>
        )}
        </div>
        <div className="segmented" role="group" aria-label="Show">
          {FILTERS.map((f) => (
            <button key={f.key} aria-pressed={filter === f.key} onClick={() => setFilter(f.key)}>
              {f.label}
            </button>
          ))}
        </div>
      </div>
      {!online && <p className="banner warn" role="status">Can't reach Message Hub. Reconnecting; what you see may be out of date.</p>}
      {online && banner && (
        <button className={`banner ${banner.warn ? 'warn' : ''}`} onClick={onSettings}>
          {banner.text}
        </button>
      )}
      <nav className="thread-list" aria-label="Conversations" ref={listRef}>
        {threads.isPending && <ListSkeleton />}
        {threads.isError && <p className="list-note">Could not load conversations. {threads.error.message}</p>}
        {threads.data && !threads.data.length && (
          <p className="list-note">{showArchived ? 'No archived conversations.' : 'No conversations yet. Connect iMessage or link WhatsApp in Settings.'}</p>
        )}
        {!showArchived && archivedCount > 0 && !deferred && (
          <button className="thread-row archived-row" onClick={() => setShowArchived(true)}>
            <Icon name="archive" size={19} />
            <span className="archived-label">Archived</span>
            <span className="muted-tag">{archivedUnread > 0 ? `${archivedUnread} unread` : archivedCount}</span>
          </button>
        )}
        {!showArchived && scheduledCount > 0 && !deferred && (
          <button className="thread-row archived-row" onClick={onScheduled}>
            <Icon name="clock" size={19} />
            <span className="archived-label">Scheduled</span>
            <span className="muted-tag">{scheduledCount}</span>
          </button>
        )}
        {threads.data && threads.data.length > 0 && !filtered.length && !deferred && (
          <p className="list-note">{filter === 'unread' ? "You're all caught up." : 'No conversations here.'}</p>
        )}
        {filtered.map((t, i) => (
          <ThreadRowButton
            key={t.tid}
            t={t}
            active={t.tid === activeTid}
            lastPinned={!!t.pinned_at && !filtered[i + 1]?.pinned_at}
            onOpen={() => onOpen(t.tid)}
            onMenu={(x, y) => setMenu({ t, at: { x, y } })}
            onPrefetch={() => prefetch(t.tid)}
          >
            <RowPreview t={t} typing={!!typing[t.tid]?.length} draft={t.tid !== activeTid ? drafts[t.tid] : undefined} unsent={outgoing[t.tid]} />
          </ThreadRowButton>
        ))}
        {deferred.length >= 2 && (
          <section className="search-results" aria-label="Matching messages">
            <h2>Messages</h2>
            {search.isPending && <p className="list-note">Searching</p>}
            {search.isError && <p className="list-note">Search failed. {search.error.message}</p>}
            {search.data && !hits.length && <p className="list-note">No messages match "{deferred}".</p>}
            {hits.map((m) => (
              <button key={m.id} className="search-row" onClick={() => onOpen(m.tid, m.id)}>
                <span className="thread-top">
                  <span className="thread-title">{m.thread_title ?? m.sender_name}</span>
                  <time className="thread-time">{listTime(m.sent_at)}</time>
                </span>
                <span className="search-body">
                  <span className={`svc-dot ${serviceClass(m.service)}`} title={SERVICE_LABEL[m.service]} />
                  {m.from_me ? 'You: ' : m.is_group && m.sender_name ? `${m.sender_name}: ` : ''}
                  <Highlight text={m.snippet ?? m.body ?? ''} />
                </span>
              </button>
            ))}
            {search.hasNextPage && (
              <button className="pill-btn more" onClick={() => search.fetchNextPage()} disabled={search.isFetchingNextPage}>
                {search.isFetchingNextPage ? 'Loading' : 'Show more results'}
              </button>
            )}
          </section>
        )}
        {aiEnabled && deferred.length >= 3 && <AiSearch query={deferred} onOpen={onOpen} />}
      </nav>
      {menu && (
        <Menu at={menu.at} label={menu.t.title} onClose={() => setMenu(null)}>
          <div className="msg-menu-items">
            {menu.muting ? (
              <>
                {([['For 8 hours', 8], ['For 1 week', 24 * 7], ['Always', null]] as const).map(([label, hours]) => (
                  <button key={label} role="menuitem" onClick={() => { setMenu(null); actions.mute(menu.t.tid, true, hours); }}><Icon name={hours ? 'clock' : 'muted'} size={16} />{label}</button>
                ))}
                <p className="note">{menu.t.networks.includes('whatsapp') ? 'Also mutes it in WhatsApp on your phone.' : 'Mutes it here. iPhone mute settings stay as they are.'}</p>
              </>
            ) : (
              <>
                {menu.t.unread > 0
                  ? <button role="menuitem" onClick={() => { setMenu(null); actions.read(menu.t.tid); }}><Icon name="check" size={16} />Mark as read</button>
                  : <button role="menuitem" onClick={() => { setMenu(null); actions.unread(menu.t.tid); }}><Icon name="unread" size={16} filled />Mark as unread</button>}
                {!menu.t.archived && <button role="menuitem" onClick={() => { setMenu(null); actions.pin(menu.t.tid, !menu.t.pinned_at); }}><Icon name="pin" size={16} />{menu.t.pinned_at ? 'Unpin' : 'Pin'}</button>}
                {menu.t.muted
                  ? <button role="menuitem" onClick={() => { setMenu(null); actions.mute(menu.t.tid, false); }}><Icon name="bell" size={16} />Unmute</button>
                  : <button role="menuitem" onClick={() => setMenu({ ...menu, muting: true })}><Icon name="muted" size={16} />Mute…</button>}
                <button role="menuitem" onClick={() => { setMenu(null); actions.archive(menu.t.tid, !menu.t.archived); }}><Icon name="archive" size={16} />{menu.t.archived ? 'Unarchive' : 'Archive'}</button>
              </>
            )}
          </div>
        </Menu>
      )}
    </aside>
  );
}

/** Grey rows in the shape of the list while it loads for the first time. */
function ListSkeleton() {
  return (
    <div role="status" aria-label="Loading conversations">
      {[62, 48, 70, 40, 56, 66, 44].map((w, i) => (
        <div key={i} className="thread-row skeleton" aria-hidden="true">
          <span className="avatar" />
          <span className="thread-main"><i style={{ width: `${w}%` }} /><i style={{ width: `${w + 22}%` }} /></span>
        </div>
      ))}
    </div>
  );
}

/** A pushpin, drawn here so it follows the text colour. */
function PinGlyph() {
  return (
    <svg className="pin-glyph" viewBox="0 0 16 16" width="11" height="11" role="img" aria-label="Pinned" fill="currentColor">
      <title>Pinned</title>
      <path d="M5 1.5h6l-.7 1.2v3.3l2 2.3v1H8.8V14L8 15l-.8-1V9.3H3v-1l2-2.3V2.7z" />
    </svg>
  );
}

/** One conversation in the list. Right-click, or press and hold on a touch screen, opens its menu (read state, Pin, Mute, Archive). */
function ThreadRowButton({ t, active, lastPinned, onOpen, onMenu, onPrefetch, children }: {
  t: ThreadSummary; active: boolean; lastPinned: boolean; onOpen: () => void; onMenu: (x: number, y: number) => void;
  onPrefetch: () => void; children: React.ReactNode;
}) {
  const press = useLongPress((x, y) => onMenu(x, y));
  return (
    <button
      className={`thread-row ${active ? 'active' : ''} ${t.unread ? 'unread' : ''} ${t.muted ? 'muted' : ''} ${t.pinned_at ? 'pinned' : ''} ${lastPinned ? 'last-pinned' : ''}`}
      onClick={onOpen}
      {...press}
      onPointerEnter={onPrefetch}
      onFocus={onPrefetch}
      aria-current={active ? 'page' : undefined}
    >
      <Avatar tid={t.tid} title={t.title} isGroup={t.is_group} version={t.avatar} />
      <span className="thread-main">
        <span className="thread-top">
          <span className="thread-title">{t.title}</span>
          {t.pinned_at && <PinGlyph />}
          {t.muted && <span className="row-glyph" role="img" aria-label={mutedLabel(t.muted_until)} title={mutedLabel(t.muted_until)}><Icon name="muted" size={13} /></span>}
          {t.last_service && (
            <span className={`svc-dot ${serviceClass(t.last_service)}`} role="img" aria-label={`Last message via ${SERVICE_LABEL[t.last_service]}`} title={`Last message via ${SERVICE_LABEL[t.last_service]}`} />
          )}
          <time className="thread-time">{listTime(t.last_at)}</time>
        </span>
        <span className="thread-bottom">
          {children}
          {t.unread > 0 && <span className={`unread-count ${t.unread === 1 ? 'one' : ''}`} aria-label={`${t.unread} unread`}>{t.unread > 99 ? '99+' : t.unread}</span>}
        </span>
      </span>
    </button>
  );
}
