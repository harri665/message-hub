import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import type { Message } from '../api.ts';
import { fullTime } from '../format.ts';
import { useDialog } from '../useDialog.ts';
import { Icon } from './Icon.tsx';

export interface MediaItem { id: number; messageId: number; mime: string; filename: string | null; description: string | null; sender: string; sentAt: string }

/** The photos and videos of some messages, in the messages' order. */
export function mediaOf(messages: Message[]): MediaItem[] {
  return messages.flatMap((m) =>
    m.unsent ? [] : m.attachments
      .filter((a) => /^(image|video)\//.test(a.mime ?? ''))
      .map((a) => ({
        id: a.id, messageId: m.id, mime: a.mime!, filename: a.filename, description: a.description ?? null,
        sender: m.from_me ? 'You' : m.sender_name ?? 'Unknown', sentAt: m.sent_at,
      })),
  );
}

/** iPhone photos (HEIC) don't open in most browsers, so those show the hub's large WebP copy. */
const fullSrc = (i: MediaItem) => `/api/attachments/${i.id}${/hei[cf]|tiff/.test(i.mime) ? '?w=1280' : ''}`;

/** Full-window photos and videos: arrow keys or a swipe move between them, a click zooms in where it lands. */
export function MediaViewer({ items, startId, onClose, onShow }: {
  items: MediaItem[]; startId: number; onClose: () => void; onShow?: (messageId: number) => void;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [id, setId] = useState(startId);
  const [zoom, setZoom] = useState<{ x: number; y: number } | null>(null);
  const swipe = useRef<number | null>(null);
  // Followed by id: a photo arriving while this is open must not switch the one being looked at.
  const index = Math.max(0, items.findIndex((i) => i.id === id));
  const item = items[index];
  useDialog(ref, onClose);

  const go = (step: number) => {
    const next = items[index + step];
    if (!next) return;
    setZoom(null);
    setId(next.id);
  };
  const goRef = useRef(go);
  goRef.current = go;
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'ArrowLeft') goRef.current(-1);
      if (e.key === 'ArrowRight') goRef.current(1);
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, []);
  // The neighbours load ahead, so moving to them is instant.
  useEffect(() => {
    for (const n of [items[index - 1], items[index + 1]]) if (n?.mime.startsWith('image/')) new Image().src = fullSrc(n);
  }, [items, index]);

  if (!item) return null;
  const point = (e: React.MouseEvent) => {
    const r = ref.current!.getBoundingClientRect();
    return { x: ((e.clientX - r.left) / r.width) * 100, y: ((e.clientY - r.top) / r.height) * 100 };
  };
  return createPortal(
    <div
      ref={ref}
      className="viewer"
      role="dialog"
      aria-modal="true"
      aria-label={`Photo ${index + 1} of ${items.length}`}
      onClick={(e) => e.target === e.currentTarget && onClose()}
      onPointerDown={(e) => { swipe.current = e.pointerType === 'mouse' ? null : e.clientX; }}
      onPointerUp={(e) => {
        const dx = swipe.current === null ? 0 : e.clientX - swipe.current;
        swipe.current = null;
        if (!zoom && Math.abs(dx) > 60) go(dx < 0 ? 1 : -1);
      }}
      onPointerMove={(e) => zoom && setZoom(point(e))}
    >
      {item.mime.startsWith('image/') ? (
        <img
          key={item.id}
          src={fullSrc(item)}
          alt={item.description ?? item.filename ?? 'Photo'}
          draggable={false}
          className={zoom ? 'zoomed' : ''}
          style={zoom ? { transformOrigin: `${zoom.x}% ${zoom.y}%` } : undefined}
          onClick={(e) => setZoom(zoom ? null : point(e))}
        />
      ) : (
        <video key={item.id} src={fullSrc(item)} controls autoPlay />
      )}
      <header className="viewer-bar">
        <span className="viewer-who">
          <strong>{item.sender}</strong>
          <span>{fullTime(item.sentAt)}</span>
        </span>
        {onShow && <button className="viewer-btn wide" onClick={() => { onClose(); onShow(item.messageId); }}>Show in chat</button>}
        <a className="viewer-btn" href={`/api/attachments/${item.id}`} download={item.filename ?? ''} aria-label="Download" title="Download"><Icon name="download" /></a>
        <button className="viewer-btn" onClick={onClose} aria-label="Close" title="Close (Esc)"><Icon name="close" /></button>
      </header>
      {index > 0 && <button className="viewer-btn prev" onClick={() => go(-1)} aria-label="Previous photo"><Icon name="back" /></button>}
      {index < items.length - 1 && <button className="viewer-btn next" onClick={() => go(1)} aria-label="Next photo"><Icon name="forward" /></button>}
      {(item.description || items.length > 1) && (
        <p className="viewer-foot">{items.length > 1 && <span>{index + 1} of {items.length}</span>}{item.description}</p>
      )}
    </div>,
    document.body,
  );
}
