import { Fragment, useCallback, useDeferredValue, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useInfiniteQuery, useQuery, useQueryClient } from '@tanstack/react-query';
import { api, SERVICE_LABEL, type Message, type MessagePage } from '../api.ts';
import { dayLabel, listTime, sameDay, serviceClass } from '../format.ts';
import { useConnected } from '../live.ts';
import { Avatar } from './Avatar.tsx';
import { Highlight } from './Highlight.tsx';
import { MessageBubble } from './MessageBubble.tsx';
import { Composer } from './Composer.tsx';
import { ClockGlyph, ScheduledBubbles } from './ScheduledBubbles.tsx';
import { HeaderTime } from './TheirTime.tsx';
import { useTyping } from '../stores.ts';
import { discardSend, retrySend, sendMessage, useOutgoing, type NewSend, type Pending } from '../outgoing.ts';
import { cachedThread, patchThread, useThreadActions } from '../threadActions.ts';
import { Details } from './Details.tsx';
import { Icon } from './Icon.tsx';
import { mediaOf, MediaViewer } from './MediaViewer.tsx';

const PAGE = 60;
const NONE: Pending[] = [];

export function ThreadView({ tid, focus, onFocus, onBack }: {
  tid: string;
  /** A message to open the conversation at (from search), or null for the latest messages. */
  focus: number | null;
  onFocus: (messageId: number | null) => void;
  onBack: () => void;
}) {
  const online = useConnected();
  const qc = useQueryClient();
  const thread = useQuery({ queryKey: ['thread', tid], queryFn: () => api.thread(tid) });
  // Pages: older ones are appended (next), newer ones prepended (previous) when opened at a message.
  const messages = useInfiniteQuery({
    queryKey: ['messages', tid, focus ?? 'latest'],
    queryFn: ({ pageParam }) => api.messages(tid, pageParam),
    initialPageParam: (focus ? { around: focus } : {}) as MessagePage,
    getNextPageParam: (last, _all, param) =>
      !last.length || (!param.around && last.length < PAGE) ? undefined : { before: last[0].sent_at },
    getPreviousPageParam: (first, _all, param) =>
      !focus || !first.length || (param.after && first.length < PAGE) || (!param.around && !param.after)
        ? undefined
        : { after: first[first.length - 1].sent_at },
  });
  const scheduled = useQuery({ queryKey: ['scheduled', tid], queryFn: () => api.scheduled(tid), refetchInterval: 5 * 60_000 });
  const [findOpen, setFindOpen] = useState(false);
  const [flash, setFlash] = useState<number | null>(null);
  const [replyTo, setReplyTo] = useState<Message | null>(null);
  const pending = useOutgoing()[tid] ?? NONE;
  const actions = useThreadActions();
  const [viewing, setViewing] = useState<number | null>(null);
  const [detailsOpen, setDetailsOpen] = useState(false);
  const [farFromBottom, setFarFromBottom] = useState(false);
  const rootRef = useRef<HTMLElement>(null);
  const scrollRef = useRef<HTMLDivElement>(null);
  const composerRef = useRef<HTMLFormElement>(null);

  const list = useMemo(() => [...(messages.data?.pages ?? [])].reverse().flat(), [messages.data]);

  // Keep the scroll area clear of the floating composer, whatever its height.
  useLayoutEffect(() => {
    const el = composerRef.current;
    const root = rootRef.current;
    if (!el || !root) return;
    const ro = new ResizeObserver(() => root.style.setProperty('--composer-space', `${el.offsetHeight + 24}px`));
    ro.observe(el);
    return () => ro.disconnect();
  }, [thread.data]);

  const media = useMemo(() => mediaOf(list), [list]);

  // "New messages" line: above the messages that were unread when the chat was opened, or that came in while the window
  // was hidden. The count is read before opening marks the chat as read, and used once the list is up to date.
  const [unreadAtOpen, setUnreadAtOpen] = useState(() => (focus ? 0 : cachedThread(qc, tid)?.unread ?? 0));
  const [newFrom, setNewFrom] = useState<{ id: number; count: number } | null>(null);
  const upToDate = messages.isSuccess && !messages.isFetching;
  useEffect(() => {
    if (!unreadAtOpen || !upToDate) return;
    setUnreadAtOpen(0);
    const incoming = list.filter((m) => !m.from_me && m.kind === 'text');
    const first = incoming[incoming.length - unreadAtOpen];
    if (first) setNewFrom({ id: first.id, count: unreadAtOpen });
  }, [unreadAtOpen, upToDate, list]);
  const seenWhenHidden = useRef<number | null>(null);
  const newest = list[list.length - 1];
  const newestRef = useRef(newest);
  newestRef.current = newest;
  useEffect(() => {
    const onHide = () => {
      if (!document.hidden) return;
      seenWhenHidden.current = newestRef.current?.id ?? null;
      setNewFrom(null);
    };
    document.addEventListener('visibilitychange', onHide);
    return () => document.removeEventListener('visibilitychange', onHide);
  }, []);
  useEffect(() => {
    if (!document.hidden || seenWhenHidden.current === null) return;
    const at = list.findIndex((m) => m.id === seenWhenHidden.current);
    const fresh = at < 0 ? [] : list.slice(at + 1).filter((m) => !m.from_me && m.kind === 'text');
    if (fresh.length) setNewFrom({ id: fresh[0].id, count: fresh.length });
  }, [list]);
  // When that line is above the visible part, a button offers to go there.
  const [newAbove, setNewAbove] = useState(false);
  useEffect(() => {
    const line = newFrom && scrollRef.current?.querySelector('.new-sep');
    if (!line) return setNewAbove(false);
    const seen = new IntersectionObserver(([e]) => {
      setNewAbove(!e.isIntersecting && e.boundingClientRect.top < (e.rootBounds?.top ?? 0));
    }, { root: scrollRef.current, rootMargin: '-80px 0px 0px 0px' });
    seen.observe(line);
    return () => seen.disconnect();
  }, [newFrom]);

  // Messages that arrive while reading further up are counted on the "Jump to latest" button.
  const [missed, setMissed] = useState(0);
  const lastSeen = useRef<number | null>(null);
  useEffect(() => {
    if (!newest) return;
    if (!farFromBottom || focus) {
      lastSeen.current = newest.id;
      setMissed(0);
      return;
    }
    const at = list.findIndex((m) => m.id === lastSeen.current);
    if (at >= 0) setMissed(list.slice(at + 1).filter((m) => !m.from_me).length);
  }, [newest, list, farFromBottom, focus]);

  // Opened at a message: bring it to the middle of the screen and flash it once.
  const focusLoaded = !!focus && list.some((m) => m.id === focus);
  const show = useCallback((id: number, behavior: ScrollBehavior) => {
    scrollRef.current?.querySelector(`[data-mid="${id}"]`)?.scrollIntoView({ block: 'center', behavior });
    setFlash(id);
  }, []);
  useEffect(() => {
    if (focus && focusLoaded) show(focus, 'instant');
  }, [focus, focusLoaded, show]);
  useEffect(() => {
    if (!flash) return;
    const t = setTimeout(() => setFlash(null), 2200);
    return () => clearTimeout(t);
  }, [flash]);
  // To the message a reply quotes, or one picked in the details: scroll when it's loaded, otherwise open the chat there.
  const jumpTo = (id: number) => (list.some((m) => m.id === id) ? show(id, 'smooth') : onFocus(id));

  // Back to the latest messages: start at the bottom again.
  useEffect(() => {
    if (!focus) scrollRef.current?.scrollTo({ top: 0 });
  }, [focus]);

  // Mark read when opened, when new messages arrive, and when the window comes back.
  const newestId = newest?.id;
  useEffect(() => {
    if (document.hidden) return;
    patchThread(qc, tid, { unread: 0 });
    api.markRead(tid).then(() => qc.invalidateQueries({ queryKey: ['threads'] })).catch(() => {});
  }, [tid, newestId, qc]);
  useEffect(() => {
    const onVisible = () => !document.hidden && api.markRead(tid).catch(() => {});
    document.addEventListener('visibilitychange', onVisible);
    return () => document.removeEventListener('visibilitychange', onVisible);
  }, [tid]);

  const send = (p: NewSend) => {
    if (focus) onFocus(null);
    setNewFrom(null);
    sendMessage(qc, tid, p);
    scrollRef.current?.scrollTo({ top: 0 });
  };

  // Ctrl/Cmd+Shift+F searches this conversation.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === 'f') {
        e.preventDefault();
        setFindOpen((o) => !o);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  const reactionSets = useQuery({ queryKey: ['reactions'], queryFn: api.reactions, staleTime: Infinity });
  const typists = useTyping()[tid] ?? [];
  const t = thread.data;
  const services = Array.from(new Set(t?.conversations.map((c) => c.lastService) ?? []));
  const lastFromMeId = [...list].reverse().find((m) => m.from_me && m.kind === 'text')?.id;

  const onScroll = (e: React.UIEvent<HTMLDivElement>) => {
    const el = e.currentTarget;
    // column-reverse: scrollTop is 0 at the newest message and negative going up.
    setFarFromBottom(-el.scrollTop > 500);
    if (el.scrollHeight + el.scrollTop - el.clientHeight < 500 && messages.hasNextPage && !messages.isFetchingNextPage) {
      messages.fetchNextPage();
    }
  };

  return (
    <section className={`thread ${detailsOpen ? 'with-details' : ''}`} ref={rootRef} aria-label={t?.title ?? 'Conversation'}>
      <div className="messages" ref={scrollRef} onScroll={onScroll}>
        <div className="messages-inner">
          {messages.isFetchingNextPage && <p className="list-note center">Loading older messages</p>}
          {!messages.hasNextPage && list.length > 0 && <p className="list-note center">Start of conversation</p>}
          {messages.isPending && <MessagesSkeleton />}
          {messages.isError && <p className="list-note center">Could not load messages. {messages.error.message}</p>}
          {list.map((m, i) => {
            const prev = list[i - 1];
            const next = list[i + 1];
            const newDay = !prev || !sameDay(prev.sent_at, m.sent_at);
            const serviceChanged = !!prev && !newDay && prev.service !== m.service;
            const grouped = (a?: Message, b?: Message) =>
              !!a && !!b && a.from_me === b.from_me && a.sender_person_id === b.sender_person_id && a.kind === 'text' && b.kind === 'text' &&
              a.service === b.service && Math.abs(new Date(b.sent_at).getTime() - new Date(a.sent_at).getTime()) < 5 * 60_000;
            return (
              <Fragment key={m.id}>
                {newDay && <div className="day-sep"><span>{dayLabel(m.sent_at)}</span></div>}
                {newFrom?.id === m.id && <div className="new-sep"><span>{newFrom.count === 1 ? 'New message' : `${newFrom.count} new messages`}</span></div>}
                {(serviceChanged || (newDay && services.length > 1)) && (
                  <div className={`seam ${serviceClass(m.service)}`}>
                    <span>{SERVICE_LABEL[m.service]}</span>
                  </div>
                )}
                <MessageBubble
                  m={m}
                  highlighted={m.id === flash}
                  isGroup={!!t?.isGroup}
                  firstInRun={newDay || newFrom?.id === m.id || serviceChanged || !grouped(prev, m)}
                  lastInRun={!grouped(m, next) || (!!next && !sameDay(m.sent_at, next.sent_at))}
                  showStatus={m.id === lastFromMeId && !pending.length}
                  onReply={() => setReplyTo(m)}
                  onOpenImage={setViewing}
                  onJump={jumpTo}
                  reactionChoices={reactionSets.data?.[t?.conversations.find((c) => c.id === m.conversation_id)?.network ?? (m.service === 'whatsapp' ? 'whatsapp' : 'apple')]}
                />
              </Fragment>
            );
          })}
          {messages.hasPreviousPage && (
            <button className="pill-btn newer" onClick={() => messages.fetchPreviousPage()} disabled={messages.isFetchingPreviousPage}>
              {messages.isFetchingPreviousPage ? 'Loading' : 'Show newer messages'}
            </button>
          )}
          {pending.map((p) => (
            <div key={p.key} className={`msg out first last ${serviceClass(p.service)} ${p.status === 'failed' ? 'failed' : 'pending'}`}>
              <div className="msg-row">
                <div className="msg-stack">
                  {p.voice ? (
                    <div className="att-file"><span className="att-name">Voice message</span></div>
                  ) : p.previewUrl ? (
                    <div className="att-media pending-media"><img src={p.previewUrl} alt={p.file?.name ?? ''} /></div>
                  ) : (
                    p.file && <div className="att-file"><span className="att-name">{p.file.name}</span></div>
                  )}
                  {p.text && <div className="bubble">{p.text}</div>}
                </div>
              </div>
              <span className="msg-meta">
                {p.status === 'sending' ? 'Sending…' : `Not delivered. ${p.error ?? ''}`}
                {p.status === 'failed' && (
                  <>
                    <button className="link-btn retry" onClick={() => retrySend(qc, tid, p.key)}>Retry</button>
                    <button className="link-btn" onClick={() => discardSend(tid, p.key)}>Discard</button>
                  </>
                )}
              </span>
            </div>
          ))}
          {!messages.hasPreviousPage && <ScheduledBubbles items={scheduled.data ?? []} />}
          {typists.length > 0 && !messages.hasPreviousPage && (
            <div className="msg in first last typing-row" aria-live="polite">
              {t?.isGroup && <span className="msg-sender">{typingLabel(typists)}</span>}
              <div className="msg-row">
                <div className="bubble typing-bubble" aria-label={typingLabel(typists)}>
                  {typists.some((x) => x.audio) ? <span className="typing-audio">Recording audio</span> : <><i /><i /><i /></>}
                </div>
              </div>
            </div>
          )}
        </div>
      </div>

      <header className="thread-head glass">
        <button className="icon-btn back" onClick={onBack} aria-label="Back to conversations"><Icon name="back" /></button>
        <Avatar tid={tid} title={t?.title ?? ''} isGroup={!!t?.isGroup} version={t?.avatar} size="small" />
        <div className="thread-head-main">
          <h2><button className="head-title" onClick={() => setDetailsOpen(true)} title="Conversation details">{t?.title ?? ''}</button></h2>
          {!online && <p className="thread-head-sub narrow-only">Reconnecting to Message Hub</p>}
          <p className={`thread-head-sub ${online ? '' : 'wide-only'}`}>
            {services.map((s, i) => (
              <Fragment key={s}>
                {i > 0 && ', '}
                <span className={`svc-text ${serviceClass(s)}`}>{SERVICE_LABEL[s]}</span>
              </Fragment>
            ))}
            {t?.isGroup && t.members.length > 0 && <span> with {t.members.length} people</span>}
            <HeaderTime timeZone={t?.timeZone} />
            {!!scheduled.data?.length && (
              <button className="sched-count" onClick={() => scrollRef.current?.scrollTo({ top: 0, behavior: 'smooth' })} title="Jump to the scheduled messages">
                <ClockGlyph /> {scheduled.data.length} scheduled
              </button>
            )}
          </p>
        </div>
        {t && (
          <span className="head-wide">
            <button className="pill-btn" onClick={() => actions.archive(tid, !t.archived)}>{t.archived ? 'Unarchive' : 'Archive'}</button>
            <MuteControl tid={tid} muted={t.muted} hasWhatsApp={t.conversations.some((c) => c.network === 'whatsapp')} />
          </span>
        )}
        <button className="icon-btn" onClick={() => setFindOpen((o) => !o)} aria-expanded={findOpen} aria-label={findOpen ? 'Close search' : 'Search this conversation'} title="Search this conversation (Ctrl+Shift+F)">
          <Icon name={findOpen ? 'close' : 'search'} />
        </button>
        <button className="icon-btn" onClick={() => setDetailsOpen((o) => !o)} aria-expanded={detailsOpen} aria-label="Conversation details" title="Details, photos, links and files"><Icon name="info" /></button>
      </header>

      {findOpen && <FindInThread tid={tid} onPick={(id) => onFocus(id)} onClose={() => setFindOpen(false)} />}

      {(farFromBottom || !!focus) && (
        <button
          className="jump glass"
          onClick={() => (focus ? onFocus(null) : scrollRef.current?.scrollTo({ top: 0, behavior: 'smooth' }))}
        >
          <Icon name="down" size={14} /> {missed ? `${missed} new message${missed === 1 ? '' : 's'}` : 'Jump to latest'}
        </button>
      )}
      {newAbove && newFrom && (
        <button className="jump top glass" onClick={() => scrollRef.current?.querySelector('.new-sep')?.scrollIntoView({ block: 'center', behavior: 'smooth' })}>
          <Icon name="up" size={14} /> {newFrom.count} unread
        </button>
      )}

      {t && <Composer ref={composerRef} thread={t} replyTo={replyTo} onClearReply={() => setReplyTo(null)} onSend={send} />}

      {viewing !== null && <MediaViewer items={media} startId={viewing} onClose={() => setViewing(null)} />}
      {detailsOpen && t && (
        <Details
          thread={t}
          onClose={() => setDetailsOpen(false)}
          onShow={(id) => {
            // On a phone the details cover the conversation.
            if (window.innerWidth <= 1100) setDetailsOpen(false);
            jumpTo(id);
          }}
        />
      )}
    </section>
  );
}

function typingLabel(list: { name: string | null; audio: boolean }[]) {
  const names = list.map((x) => x.name).filter(Boolean) as string[];
  const verb = list.some((x) => x.audio) ? 'recording audio' : 'typing';
  if (!names.length) return `${verb[0].toUpperCase()}${verb.slice(1)}`;
  if (names.length === 1) return `${names[0]} is ${verb}`;
  return `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]} are ${verb}`;
}

/** Search inside one conversation; picking a result opens the conversation at that message. */
function FindInThread({ tid, onPick, onClose }: { tid: string; onPick: (id: number) => void; onClose: () => void }) {
  const [text, setText] = useState('');
  const query = useDeferredValue(text.trim());
  const results = useQuery({
    queryKey: ['search', query, tid],
    queryFn: () => api.search(query, { tid, limit: 50 }),
    enabled: query.length >= 2,
  });
  return (
    <div className="find glass" role="search">
      <input
        className="search-field"
        type="search"
        autoFocus
        placeholder="Search this conversation"
        value={text}
        onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}
        aria-label="Search this conversation"
      />
      {query.length >= 2 && (
        <div className="find-results">
          {results.isPending && <p className="list-note">Searching</p>}
          {results.data && !results.data.length && <p className="list-note">No messages match "{query}".</p>}
          {results.data?.map((m) => (
            <button key={m.id} className="search-row" onClick={() => onPick(m.id)}>
              <span className="thread-top">
                <span className="thread-title">{m.from_me ? 'You' : (m.sender_name ?? 'Unknown')}</span>
                <time className="thread-time">{listTime(m.sent_at)}</time>
              </span>
              <span className="search-body"><Highlight text={m.snippet ?? m.body ?? ''} /></span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

/** Grey bubbles while a conversation loads for the first time. */
function MessagesSkeleton() {
  return (
    <div role="status" aria-label="Loading messages">
      {[180, 260, 140, 220, 300, 160].map((w, i) => (
        <div key={i} className={`msg first last skeleton ${i % 3 === 1 ? 'out' : 'in'}`} aria-hidden="true"><i style={{ width: w }} /></div>
      ))}
    </div>
  );
}

/** Mute or unmute this conversation. WhatsApp chats change on the WhatsApp account too, so the phone matches. */
function MuteControl({ tid, muted, hasWhatsApp }: { tid: string; muted: boolean; hasWhatsApp: boolean }) {
  const actions = useThreadActions();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const onDown = (e: PointerEvent) => !ref.current?.contains(e.target as Node) && setOpen(false);
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && setOpen(false);
    document.addEventListener('pointerdown', onDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('pointerdown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [open]);
  const apply = async (next: boolean, hours: number | null = null) => {
    setBusy(true);
    if (await actions.mute(tid, next, hours)) setOpen(false);
    setBusy(false);
  };
  if (muted) return <button className="pill-btn" disabled={busy} onClick={() => apply(false)}>{busy ? 'Unmuting' : 'Unmute'}</button>;
  return (
    <div className="mute" ref={ref}>
      <button className="pill-btn" aria-expanded={open} onClick={() => setOpen((o) => !o)}>Mute</button>
      {open && (
        <div className="mute-menu glass" role="menu">
          <button role="menuitem" disabled={busy} onClick={() => apply(true, 8)}>For 8 hours</button>
          <button role="menuitem" disabled={busy} onClick={() => apply(true, 24 * 7)}>For 1 week</button>
          <button role="menuitem" disabled={busy} onClick={() => apply(true)}>Always</button>
          <p className="note">{hasWhatsApp ? 'Also mutes it in WhatsApp on your phone.' : 'Mutes it here. iPhone mute settings stay as they are.'}</p>
        </div>
      )}
    </div>
  );
}
