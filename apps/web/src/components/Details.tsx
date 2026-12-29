import { useMemo, useRef, useState } from 'react';
import { useInfiniteQuery } from '@tanstack/react-query';
import { api, SERVICE_LABEL, type ThreadDetail } from '../api.ts';
import { copyWithToast } from '../clipboard.ts';
import { fileSize, listTime } from '../format.ts';
import { useThreadActions } from '../threadActions.ts';
import { useDialog } from '../useDialog.ts';
import { Avatar } from './Avatar.tsx';
import { Icon } from './Icon.tsx';
import { TimeZoneSetting } from './TheirTime.tsx';
import { mediaOf, MediaViewer } from './MediaViewer.tsx';

const TABS = [
  { has: 'image', label: 'Photos', none: 'No photos yet.' },
  { has: 'video', label: 'Videos', none: 'No videos yet.' },
  { has: 'link', label: 'Links', none: 'No links yet.' },
  { has: 'file', label: 'Files', none: 'No files yet.' },
] as const;
type Tab = (typeof TABS)[number]['has'];
const PAGE = 40;

/** Who is in a conversation, its settings, and everything shared in it. */
export function Details({ thread: t, onClose, onShow }: { thread: ThreadDetail; onClose: () => void; onShow: (messageId: number) => void }) {
  const ref = useRef<HTMLElement>(null);
  const actions = useThreadActions();
  const [busy, setBusy] = useState(false);
  const [muting, setMuting] = useState(false);
  useDialog(ref, onClose);
  const act = async (fn: () => Promise<unknown>) => {
    setBusy(true);
    await fn();
    setBusy(false);
    setMuting(false);
  };
  const hasWhatsApp = t.conversations.some((c) => c.network === 'whatsapp');
  return (
    <aside ref={ref} className="details glass" role="dialog" aria-label="Conversation details">
      <header className="details-head">
        <h2>Details</h2>
        <button className="icon-btn" onClick={onClose} aria-label="Close details" title="Close (Esc)"><Icon name="close" /></button>
      </header>
      <div className="details-body">
        <div className="details-who">
          <Avatar tid={t.tid} title={t.title} isGroup={t.isGroup} version={t.avatar} size="large" />
          <h3>{t.title}</h3>
          <p>{[...new Set(t.conversations.map((c) => SERVICE_LABEL[c.lastService]))].join(', ')}</p>
        </div>
        <div className="details-actions">
          {t.muted
            ? <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.mute(t.tid, false))}>Unmute</button>
            : <button className="pill-btn" disabled={busy} aria-expanded={muting} onClick={() => setMuting((m) => !m)}>Mute</button>}
          {!t.archived && <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.pin(t.tid, !t.pinned))}>{t.pinned ? 'Unpin' : 'Pin'}</button>}
          <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.archive(t.tid, !t.archived))}>{t.archived ? 'Unarchive' : 'Archive'}</button>
          <button className="pill-btn" disabled={busy} onClick={() => actions.unread(t.tid)}>Mark unread</button>
        </div>
        {muting && !t.muted && (
          <div className="details-mute">
            <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.mute(t.tid, true, 8))}>8 hours</button>
            <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.mute(t.tid, true, 24 * 7))}>1 week</button>
            <button className="pill-btn" disabled={busy} onClick={() => act(() => actions.mute(t.tid, true))}>Always</button>
          </div>
        )}
        {hasWhatsApp && <p className="note center">Mute and archive also change in WhatsApp on your phone.</p>}

        <h3 className="group-title">{t.isGroup ? `${t.members.length} people` : 'Contact'}</h3>
        <div className="group">
          {t.members.map((m) => (
            <button key={m.id} className="group-row details-member" onClick={() => copyWithToast(m.address, 'Address copied')} title="Copy the address">
              <span>{m.name ?? m.address}</span>
              {m.name && <span className="value">{m.address}</span>}
            </button>
          ))}
        </div>

        {t.tid.startsWith('p') && <TimeZoneSetting key={t.tid} thread={t} />}

        <h3 className="group-title">Shared</h3>
        <Shared tid={t.tid} onShow={onShow} />
      </div>
    </aside>
  );
}

function Shared({ tid, onShow }: { tid: string; onShow: (messageId: number) => void }) {
  const [tab, setTab] = useState<Tab>('image');
  const [open, setOpen] = useState<number | null>(null);
  const found = useInfiniteQuery({
    queryKey: ['search', 'shared', tab, tid],
    queryFn: ({ pageParam }) => api.search(`has: ${tab}`, { tid, limit: PAGE, offset: pageParam }),
    initialPageParam: 0,
    getNextPageParam: (last, all) => (last.length < PAGE ? undefined : all.length * PAGE),
  });
  const messages = useMemo(() => found.data?.pages.flat() ?? [], [found.data]);
  const media = useMemo(() => mediaOf(messages).filter((i) => i.mime.startsWith(`${tab}/`)), [messages, tab]);
  const files = tab === 'file' ? messages.flatMap((m) => m.attachments.filter((a) => !/^(image|video|audio)\//.test(a.mime ?? '')).map((a) => ({ a, m }))) : [];
  const links = tab === 'link'
    ? messages.flatMap((m) => (m.body?.match(/(?:https?:\/\/|www\.)[^\s<]+[^\s<.,:;"')\]]/gi) ?? []).map((raw, i) => ({ raw, m, key: `${m.id}-${i}` })))
    : [];
  return (
    <>
      <div className="segmented" role="group" aria-label="Kind">
        {TABS.map((x) => <button key={x.has} aria-pressed={tab === x.has} onClick={() => setTab(x.has)}>{x.label}</button>)}
      </div>
      {found.isPending && <p className="list-note">Loading</p>}
      {found.isError && <p className="list-note">Could not load these. {found.error.message}</p>}
      {found.data && !messages.length && <p className="list-note">{TABS.find((x) => x.has === tab)!.none}</p>}
      {media.length > 0 && (
        <div className="media-grid">
          {media.map((i) => (
            <button key={i.id} onClick={() => setOpen(i.id)} aria-label={i.description ?? i.filename ?? 'Open'} title={`${i.sender}, ${listTime(i.sentAt)}`}>
              {tab === 'image'
                ? <img src={`/api/attachments/${i.id}?w=320`} alt="" loading="lazy" decoding="async" />
                : <><Icon name="play" filled /><span className="att-size">{listTime(i.sentAt)}</span></>}
            </button>
          ))}
        </div>
      )}
      {links.map(({ raw, m, key }) => (
        <div key={key} className="shared-row">
          <a href={/^http/i.test(raw) ? raw : `https://${raw}`} target="_blank" rel="noreferrer noopener">{raw.replace(/^https?:\/\/(www\.)?/i, '')}</a>
          <button className="link-btn" onClick={() => onShow(m.id)} title="Show in chat">{listTime(m.sent_at)}</button>
        </div>
      ))}
      {files.map(({ a, m }) => (
        <div key={a.id} className="shared-row">
          <a href={`/api/attachments/${a.id}`} target="_blank" rel="noreferrer" download={a.filename ?? undefined}>{a.filename ?? 'File'} <span className="att-size">{fileSize(a.size)}</span></a>
          <button className="link-btn" onClick={() => onShow(m.id)} title="Show in chat">{listTime(m.sent_at)}</button>
        </div>
      ))}
      {found.hasNextPage && (
        <button className="pill-btn more" onClick={() => found.fetchNextPage()} disabled={found.isFetchingNextPage}>{found.isFetchingNextPage ? 'Loading' : 'Show more'}</button>
      )}
      {open !== null && <MediaViewer items={media} startId={open} onClose={() => setOpen(null)} onShow={onShow} />}
    </>
  );
}
