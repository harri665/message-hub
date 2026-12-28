// Short messages at the bottom of the window ("Copied", "Chat archived" with Undo). Shown by components/Toaster.tsx.
import { useSyncExternalStore } from 'react';
import { createStore } from './createStore.ts';

export interface Toast { id: number; text: string; bad?: boolean; action?: { label: string; run: () => void } }

const MAX = 3;
const store = createStore<Toast[]>([]);
let nextId = 1;

export function dismissToast(id: number) {
  store.set(store.get().filter((t) => t.id !== id));
}

export function toast(text: string, opts: Omit<Toast, 'id' | 'text'> = {}) {
  const id = nextId++;
  store.set([...store.get().filter((t) => t.text !== text), { id, text, ...opts }].slice(-MAX));
  setTimeout(() => dismissToast(id), opts.action || opts.bad ? 7000 : 2500);
}

export const errorText = (e: unknown, fallback: string) => (e instanceof Error && e.message ? e.message : fallback);
export const toastError = (e: unknown, fallback: string) => toast(errorText(e, fallback), { bad: true });

export const useToasts = () => useSyncExternalStore(store.subscribe, store.get);
