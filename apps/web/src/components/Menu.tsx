import { useEffect, useLayoutEffect, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';
import { createPortal } from 'react-dom';

/** A menu opened at a point and kept inside the window. Arrow keys move, Escape or a click elsewhere closes it. */
export function Menu({ at, label, onClose, bar, children }: {
  at: { x: number; y: number }; label: string; onClose: () => void;
  /** Floats above the menu: a message's reactions. */
  bar?: ReactNode;
  children: ReactNode;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState(at);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const place = () => {
      // offsetWidth/Height ignore the opening animation's scale.
      const pad = 8;
      setPos({
        x: Math.max(pad, Math.min(at.x, window.innerWidth - el.offsetWidth - pad)),
        y: at.y + el.offsetHeight + pad > window.innerHeight ? Math.max(pad, at.y - el.offsetHeight) : at.y,
      });
    };
    place();
    const ro = new ResizeObserver(place);
    ro.observe(el);
    return () => ro.disconnect();
  }, [at]);
  const close = useRef(onClose);
  close.current = onClose;
  useEffect(() => {
    const before = document.activeElement as HTMLElement | null;
    const onDown = (e: PointerEvent) => !ref.current?.contains(e.target as Node) && close.current();
    const dismiss = () => close.current();
    document.addEventListener('pointerdown', onDown, true);
    window.addEventListener('resize', dismiss);
    document.addEventListener('scroll', dismiss, true);
    ref.current?.querySelector<HTMLButtonElement>('button')?.focus({ preventScroll: true });
    return () => {
      document.removeEventListener('pointerdown', onDown, true);
      window.removeEventListener('resize', dismiss);
      document.removeEventListener('scroll', dismiss, true);
      // Give focus back, unless the chosen action already moved it (Reply goes to the message box).
      if (document.activeElement === document.body) before?.focus({ preventScroll: true });
    };
  }, []);
  const onKey = (e: KeyboardEvent) => {
    if (e.key === 'Escape' || e.key === 'Tab') {
      e.preventDefault();
      e.stopPropagation();
      onClose();
      return;
    }
    const step = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (!step) return;
    e.preventDefault();
    const items = [...(ref.current?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? [])];
    const i = items.indexOf(document.activeElement as HTMLButtonElement);
    items[(i + step + items.length) % items.length]?.focus();
  };
  return createPortal(
    <div ref={ref} className="menu-pop" role="menu" aria-label={label} style={{ left: pos.x, top: pos.y }} onKeyDown={onKey} onContextMenu={(e) => e.preventDefault()}>
      {bar && <div className="menu-bar glass">{bar}</div>}
      <div className="msg-menu glass">{children}</div>
    </div>,
    document.body,
  );
}
