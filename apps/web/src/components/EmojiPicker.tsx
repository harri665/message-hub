import { useEffect, useRef, useState } from 'react';
import { popularEmoji, recentEmoji, searchEmoji } from '../emoji/emoji.ts';

/** Browse or search for an emoji. Opened from the composer; it stays open so several can be added. */
export function EmojiPicker({ onPick, onClose }: { onPick: (emoji: string) => void; onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const [query, setQuery] = useState('');
  const [recent] = useState(recentEmoji);
  const close = useRef(onClose);
  close.current = onClose;
  useEffect(() => {
    // The button that opens the picker toggles it, so a press there isn't "outside".
    const onDown = (e: PointerEvent) => {
      const el = e.target as Element;
      if (!ref.current?.contains(el) && !el.closest('[data-emoji-toggle]')) close.current();
    };
    document.addEventListener('pointerdown', onDown);
    return () => document.removeEventListener('pointerdown', onDown);
  }, []);
  const q = query.trim().replace(/\s+/g, '_');
  const found = q.length >= 2 ? searchEmoji(q, 96) : null;
  const grid = (list: { emoji: string; name: string }[]) => (
    <div className="emoji-grid">
      {list.map((e) => (
        <button key={e.emoji} type="button" onClick={() => onPick(e.emoji)} title={e.name.replaceAll('_', ' ')} aria-label={e.name.replaceAll('_', ' ')}>{e.emoji}</button>
      ))}
    </div>
  );
  return (
    <div ref={ref} className="emoji-picker glass" role="dialog" aria-label="Emoji" onKeyDown={(e) => { if (e.key === 'Escape') { e.preventDefault(); onClose(); } }}>
      <input
        className="search-field"
        type="search"
        autoFocus
        placeholder="Search emoji"
        aria-label="Search emoji"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        onKeyDown={(e) => {
          if (e.key !== 'Enter') return;
          // Inside the composer's form: Enter here picks, it must not send the message.
          e.preventDefault();
          if (found?.[0]) onPick(found[0].emoji);
        }}
      />
      <div className="emoji-scroll">
        {found ? (
          found.length ? grid(found) : <p className="list-note">No emoji match "{query.trim()}".</p>
        ) : (
          <>
            {recent.length > 0 && <><h3>Recent</h3>{grid(recent.map((emoji) => ({ emoji, name: emoji })))}</>}
            <h3>Popular</h3>
            {grid(popularEmoji(240))}
          </>
        )}
      </div>
    </div>
  );
}
