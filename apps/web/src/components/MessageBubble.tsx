import { useCallback, useEffect, useRef, useState, type CSSProperties } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import type { Attachment, Message } from '../api.ts';
import { api, SERVICE_LABEL } from '../api.ts';
import { clock, fileSize, fullTime, serviceClass } from '../format.ts';
import { LinkCard, useLinkPreview } from './LinkPreview.tsx';
import { copyWithToast } from '../clipboard.ts';
import { useLongPress } from '../longPress.ts';
import { isJumboEmoji, RichText } from '../richText.tsx';
import { Avatar } from './Avatar.tsx';
import { Icon } from './Icon.tsx';
import { Menu } from './Menu.tsx';
import { VoicePlayer } from './VoicePlayer.tsx';

function ImageAttachment({ a, src, box, onOpenImage }: {
  a: Attachment; src: string; box: CSSProperties; onOpenImage: (attachmentId: number) => void;
}) {
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const url = attempt ? `${src}?retry=${attempt}` : src;
  // Bubbles show a 640px-wide copy made by the server; the full photo loads only when opened.
  const thumb = `${url}${url.includes('?') ? '&' : '?'}w=640`;
  if (failed) {
    return (
      <div className="att-missing" style={{ ...box, aspectRatio: undefined }}>
        <span>Photo didn't load</span>
        <button type="button" className="link-btn" onClick={() => { setFailed(false); setAttempt((n) => n + 1); }}>
          Try again
        </button>
      </div>
    );
  }
  return (
    <button
      type="button"
      className="att-media"
      style={box}
      onClick={() => onOpenImage(a.id)}
      aria-label={`Open ${a.description ? `photo: ${a.description}` : (a.filename ?? 'photo')}`}
      title={a.description ? `AI description: ${a.description}` : undefined}
    >
      <img src={thumb} alt={a.description ?? a.filename ?? 'Image'} loading="lazy" decoding="async" onError={() => setFailed(true)} />
    </button>
  );
}

function AttachmentView({ a, onOpenImage }: { a: Attachment; onOpenImage: (attachmentId: number) => void }) {
  const src = `/api/attachments/${a.id}`;
  const mime = a.mime ?? '';
  // Reserve the final box before the file loads so the list doesn't jump; tiny images get a readable minimum.
  const box = {
    width: `${Math.max(Math.min(a.width ?? 320, 320), 120)}px`,
    maxWidth: '100%',
    ...(a.width && a.height ? { aspectRatio: `${a.width} / ${a.height}` } : {}),
  };
  if (mime.startsWith('image/')) {
    return <ImageAttachment a={a} src={src} box={box} onOpenImage={onOpenImage} />;
  }
  if (mime.startsWith('video/')) {
    return <video className="att-media" src={src} controls preload="metadata" style={box} />;
  }
  if (mime.startsWith('audio/')) {
    return <VoicePlayer src={src} />;
  }
  return (
    <a className="att-file" href={src} target="_blank" rel="noreferrer" download={a.filename ?? undefined}>
      <Icon name="file" size={22} />
      <span className="att-text">
        <span className="att-name">{a.filename ?? 'File'}</span>
        <span className="att-size">{['File', fileSize(a.size)].filter(Boolean).join(' · ')}</span>
      </span>
    </a>
  );
}

function statusText(m: Message) {
  if (m.status === 'failed') return 'Not delivered';
  if (m.read_at) return `Read ${clock(m.read_at)}`;
  if (m.delivered_at) return 'Delivered';
  return 'Sent';
}

/** Sends my reaction to a message. Picking my current reaction again removes it. */
function useReact(m: Message, onDone: () => void) {
  const qc = useQueryClient();
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const mine = m.reactions.find((r) => r.fromMe)?.emoji ?? null;
  const pick = async (emoji: string) => {
    setBusy(emoji);
    setError(null);
    try {
      await api.react(m.id, emoji === mine ? null : emoji);
      await qc.invalidateQueries({ queryKey: ['messages'] });
      onDone();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not react');
    } finally {
      setBusy(null);
    }
  };
  return { mine, busy, error, pick };
}

function ReactionRow({ choices, mine, busy, pick }: { choices: string[]; mine: string | null; busy: string | null; pick: (e: string) => void }) {
  return (
    <div className="react-choices" role="group" aria-label="React">
      {choices.map((e) => (
        <button
          key={e}
          type="button"
          role="menuitemradio"
          aria-checked={e === mine}
          className={e === mine ? 'mine' : ''}
          disabled={!!busy}
          onClick={() => pick(e)}
          title={e === mine ? 'Remove your reaction' : undefined}
        >
          {e}
        </button>
      ))}
    </div>
  );
}

/** Picks my reaction. iMessage offers its six tapbacks, WhatsApp a row of common emoji. Picking the current one removes it. */
function ReactionPicker({ m, choices, onClose }: { m: Message; choices: string[]; onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const { mine, busy, error, pick } = useReact(m, onClose);

  useEffect(() => {
    // The React button toggles the picker itself, so clicks on it don't count as outside.
    const onDown = (e: PointerEvent) => !ref.current?.parentElement?.contains(e.target as Node) && onClose();
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    document.addEventListener('pointerdown', onDown);
    document.addEventListener('keydown', onKey);
    ref.current?.querySelector<HTMLButtonElement>('button')?.focus();
    return () => {
      document.removeEventListener('pointerdown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [onClose]);

  return (
    <div ref={ref} className="react-picker glass" role="menu" aria-label="React">
      <ReactionRow choices={choices} mine={mine} busy={busy} pick={pick} />
      {busy && <p className="note">Sending</p>}
      {error && <p className="form-error" role="alert">{error}</p>}
    </div>
  );
}

/** The message menu, opened by right-clicking a message or pressing and holding it: the reactions, then Reply and Copy. */
function MessageMenu({ m, at, link, choices, onReply, onClose }: {
  m: Message; at: { x: number; y: number }; link: string | null; choices?: string[]; onReply: () => void; onClose: () => void;
}) {
  const { mine, busy, error, pick } = useReact(m, onClose);
  const canReact = !m.unsent && !!choices?.length;
  const copy = (text: string) => {
    onClose();
    copyWithToast(text);
  };
  return (
    <Menu at={at} label="Message" onClose={onClose} bar={canReact && <ReactionRow choices={choices!} mine={mine} busy={busy} pick={pick} />}>
      {busy && <p className="note">Sending</p>}
      {error && <p className="form-error" role="alert">{error}</p>}
      <div className="msg-menu-items">
        <button type="button" role="menuitem" onClick={() => { onClose(); onReply(); }}><Icon name="reply" size={16} />Reply</button>
        {!m.unsent && !!m.body && <button type="button" role="menuitem" onClick={() => copy(m.body!)}><Icon name="copy" size={16} />Copy</button>}
        {link && <button type="button" role="menuitem" onClick={() => copy(link)}><Icon name="link" size={16} />Copy Link</button>}
      </div>
      <p className="note msg-menu-when">{fullTime(m.sent_at)}</p>
    </Menu>
  );
}

/** Right-click, or press and hold on a touch screen, opens the message menu. */
function useMessageMenu() {
  const [menu, setMenu] = useState<{ x: number; y: number; link: string | null } | null>(null);
  const handlers = useLongPress((x, y, target) => {
    const a = (target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
    setMenu({ x, y, link: a?.href ?? null });
  });
  const close = useCallback(() => setMenu(null), []);
  /** From the More button: the menu opens under it. */
  const openUnder = (el: Element) => {
    const r = el.getBoundingClientRect();
    setMenu({ x: r.left, y: r.bottom + 4, link: null });
  };
  return { menu, close, handlers, openUnder };
}

export function MessageBubble({
  m, isGroup, firstInRun, lastInRun, showStatus, senderPhoto, highlighted, onReply, onOpenImage, onJump, reactionChoices,
}: {
  m: Message; isGroup: boolean; firstInRun: boolean; lastInRun: boolean; showStatus: boolean;
  /** Version of the sender's photo in a group, when there is one. */
  senderPhoto?: string | null;
  highlighted?: boolean; onReply: () => void;
  onOpenImage: (attachmentId: number) => void;
  /** Goes to the message this one replies to. */
  onJump: (messageId: number) => void;
  /** Reactions this message's service can send; none while they're loading. */
  reactionChoices?: string[];
}) {
  const [picking, setPicking] = useState(false);
  const { menu, close: closeMenu, handlers: menuHandlers, openUnder } = useMessageMenu();
  if (m.kind === 'system') {
    return (
      <p className={`system-msg ${highlighted ? 'hit' : ''}`} data-mid={m.id}>
        {m.from_me ? 'You' : m.sender_name ?? 'Someone'} {m.body}
      </p>
    );
  }
  const side = m.from_me ? 'out' : 'in';
  // A link with a preview shows as a card; the text bubble keeps only the words around it.
  const card = useLinkPreview(m);
  const text = card ? card.rest : m.body;
  const hasText = !!text && !m.unsent;
  // The same reactions together, with how many.
  const reactions = new Map<string, { mine: boolean; who: string[] }>();
  for (const r of m.reactions) {
    const g = reactions.get(r.emoji) ?? { mine: false, who: [] };
    g.mine ||= r.fromMe;
    g.who.push(r.fromMe ? 'You' : r.name ?? 'Someone');
    reactions.set(r.emoji, g);
  }
  const quote = m.reply_to_id && (
    <button type="button" className="msg-quote" onClick={() => onJump(m.reply_to_id!)} title="Go to this message">
      <span className="quote-name">{m.reply_to_from_me ? 'You' : m.reply_to_name ?? 'Someone'}</span>
      <span className="quote-body">{m.reply_to_body ?? 'Attachment'}</span>
    </button>
  );
  const inside = hasText && !isJumboEmoji(text!);
  return (
    <div
      className={`msg ${side} ${serviceClass(m.service)} ${firstInRun ? 'first' : ''} ${lastInRun ? 'last' : ''} ${highlighted ? 'hit' : ''} ${menu ? 'menu-open' : ''} ${isGroup && !m.from_me ? 'with-avatar' : ''}`}
      data-mid={m.id}
    >
      {isGroup && !m.from_me && firstInRun && <span className="msg-sender">{m.sender_name}</span>}
      <div className="msg-row">
        {isGroup && !m.from_me && lastInRun && (
          <Avatar tid={`p${m.sender_person_id}`} title={m.sender_name ?? ''} isGroup={false} version={senderPhoto} size="tiny" />
        )}
        <div
          className={`msg-stack ${m.reactions.length ? 'has-reactions' : ''}`}
          title={`${fullTime(m.sent_at)} via ${SERVICE_LABEL[m.service]}`}
          {...menuHandlers}
        >
          {!inside && quote}
          {m.attachments.map((a) => (
            <AttachmentView key={a.id} a={a} onOpenImage={onOpenImage} />
          ))}
          {m.unsent && <div className="bubble unsent">Message unsent</div>}
          {hasText && (
            <div className={`bubble ${isJumboEmoji(text!) ? 'jumbo' : ''}`} dir="auto">
              {inside && quote}
              <RichText text={text!} whatsapp={m.service === 'whatsapp'} />
              {m.edited_at && <span className="edited"> (edited)</span>}
            </div>
          )}
          {card && <LinkCard p={card} />}
          {m.reactions.length > 0 && (
            <div className="reactions" aria-label="Reactions">
              {[...reactions].map(([emoji, r]) => (
                <span key={emoji} className={`reaction ${r.mine ? 'mine' : ''}`} title={r.who.join(', ')}>
                  {emoji}{r.who.length > 1 && <b>{r.who.length}</b>}
                </span>
              ))}
            </div>
          )}
        </div>
        <div className={`msg-actions ${picking ? 'open' : ''}`}>
          {!m.unsent && !!reactionChoices?.length && (
            <button className="msg-action" onClick={() => setPicking((p) => !p)} aria-expanded={picking} aria-label="React" title="React"><Icon name="smile" size={16} /></button>
          )}
          <button className="msg-action" onClick={onReply} aria-label="Reply" title="Reply"><Icon name="reply" size={16} /></button>
          <button className="msg-action" onClick={(e) => openUnder(e.currentTarget)} aria-label="More" title="More"><Icon name="more" size={16} /></button>
          <time className="msg-time" dateTime={m.sent_at}>{clock(m.sent_at)}</time>
          {picking && reactionChoices && <ReactionPicker m={m} choices={reactionChoices} onClose={() => setPicking(false)} />}
        </div>
      </div>
      {menu && <MessageMenu m={m} at={menu} link={menu.link} choices={reactionChoices} onReply={onReply} onClose={closeMenu} />}
      {showStatus && m.from_me && <span className="msg-meta">{statusText(m)}</span>}
    </div>
  );
}
