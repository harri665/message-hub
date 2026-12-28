// Display and typing preferences. They belong to this device, so they live in localStorage and survive signing out.
import { useSyncExternalStore } from 'react';
import { createStore } from './createStore.ts';

export type Theme = 'system' | 'light' | 'dark';
export type TextSize = 'small' | 'default' | 'large' | 'larger';
export interface Prefs {
  theme: Theme;
  textSize: TextSize;
  /** Enter sends and Shift+Enter starts a new line. Off: Enter starts a new line and Ctrl+Enter sends. */
  enterSends: boolean;
}

const KEY = 'mh-prefs';
const SIZES: Record<TextSize, string> = { small: '13px', default: '14px', large: '16px', larger: '18px' };

/** Touch keyboards have no Shift+Enter, so Enter starts a new line there unless the setting says otherwise. */
const defaults = (): Prefs => ({ theme: 'system', textSize: 'default', enterSends: !matchMedia('(hover: none) and (pointer: coarse)').matches });

function load(): Prefs {
  const base = defaults();
  try {
    const saved = JSON.parse(localStorage.getItem(KEY) ?? '{}') as Partial<Prefs>;
    return {
      theme: saved.theme === 'light' || saved.theme === 'dark' ? saved.theme : base.theme,
      textSize: saved.textSize && Object.hasOwn(SIZES, saved.textSize) ? saved.textSize : base.textSize,
      enterSends: typeof saved.enterSends === 'boolean' ? saved.enterSends : base.enterSends,
    };
  } catch {
    return base;
  }
}

const store = createStore<Prefs>(load());

function apply(p: Prefs) {
  const root = document.documentElement;
  if (p.theme === 'system') delete root.dataset.theme;
  else root.dataset.theme = p.theme;
  root.style.setProperty('--msg-size', SIZES[p.textSize]);
  // The browser's own bars follow the chosen theme, not only the system's.
  for (const meta of document.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')) {
    const own = meta.media.includes('dark') ? 'dark' : 'light';
    meta.content = (p.theme === 'system' ? own : p.theme) === 'dark' ? '#0d1019' : '#e9edf3';
  }
}

/** Called once before the first render. */
export function startPrefs() {
  apply(store.get());
  window.addEventListener('storage', (e) => {
    if (e.key !== KEY) return;
    store.set(load());
    apply(store.get());
  });
}

export function setPrefs(change: Partial<Prefs>) {
  const next = { ...store.get(), ...change };
  store.set(next);
  apply(next);
  try {
    // Only what was chosen is saved, so the Enter default can still follow the device.
    const saved = JSON.parse(localStorage.getItem(KEY) ?? '{}');
    localStorage.setItem(KEY, JSON.stringify({ ...saved, ...change }));
  } catch {
    /* storage unavailable: the choice lasts until the page closes */
  }
}

export const usePrefs = () => useSyncExternalStore(store.subscribe, store.get);
