// Messages typed here that the hub hasn't confirmed yet. They are kept outside the conversation view, so switching to
// another chat while something is sending (or after it failed) doesn't lose it.
import { useEffect, useSyncExternalStore } from 'react';
import type { QueryClient } from '@tanstack/react-query';
import { api, type Service, type ThreadSummary } from './api.ts';
import { createStore } from './createStore.ts';
import { errorText, toast } from './toast.ts';

export interface Pending {
  key: string;
  text?: string;
  file?: File;
  /** Object URL of an image being sent, shown until the server has it. */
  previewUrl?: string;
  /** A recorded voice message (converted to each service's voice note format by the hub). */
  voice?: boolean;
  conversationId: number;
  service: Service;
  replyToId?: number;
  status: 'sending' | 'failed';
  error?: string;
}
export type NewSend = Omit<Pending, 'key' | 'status' | 'error'>;

const store = createStore<Record<string, Pending[]>>({});
/** One send at a time per conversation, so messages and files arrive in the order they were sent. */
const queues = new Map<string, Promise<void>>();

function update(tid: string, fn: (list: Pending[]) => Pending[]) {
  const next = { ...store.get() };
  const list = fn(next[tid] ?? []);
  if (list.length) next[tid] = list;
  else delete next[tid];
  store.set(next);
}
const find = (tid: string, key: string) => store.get()[tid]?.find((p) => p.key === key);

function remove(tid: string, key: string) {
  const p = find(tid, key);
  if (p?.previewUrl) URL.revokeObjectURL(p.previewUrl);
  update(tid, (l) => l.filter((x) => x.key !== key));
}

async function attempt(qc: QueryClient, tid: string, key: string) {
  const p = find(tid, key);
  if (!p) return;
  try {
    if (p.file) await api.sendFile(tid, p.file, p.conversationId, p.text, p.voice);
    else await api.send(tid, { text: p.text!, conversationId: p.conversationId, replyToId: p.replyToId });
  } catch (e) {
    update(tid, (l) => l.map((x) => (x.key === key ? { ...x, status: 'failed', error: errorText(e, 'Not sent') } : x)));
    if (find(tid, key) && !location.hash.startsWith(`#/t/${tid}`)) {
      const title = qc.getQueryData<ThreadSummary[]>(['threads', 'inbox'])?.find((t) => t.tid === tid)?.title;
      toast(title ? `Message to ${title} was not sent` : 'A message was not sent', {
        bad: true, action: { label: 'Open', run: () => { location.hash = `#/t/${tid}`; } },
      });
    }
    return;
  }
  // The sending bubble stays until the real message has loaded, so it doesn't blink. The next send needn't wait for that.
  qc.invalidateQueries({ queryKey: ['messages', tid] }).finally(() => remove(tid, key));
  qc.invalidateQueries({ queryKey: ['threads'] });
}

function enqueue(qc: QueryClient, tid: string, key: string) {
  queues.set(tid, (queues.get(tid) ?? Promise.resolve()).then(() => attempt(qc, tid, key)));
}

export function sendMessage(qc: QueryClient, tid: string, p: NewSend) {
  const key = `${Date.now()}-${Math.random()}`;
  update(tid, (l) => [...l, { ...p, key, status: 'sending' }]);
  enqueue(qc, tid, key);
}

export function retrySend(qc: QueryClient, tid: string, key: string) {
  update(tid, (l) => l.map((x) => (x.key === key ? { ...x, status: 'sending', error: undefined } : x)));
  enqueue(qc, tid, key);
}

export const discardSend = remove;

/** Sign-out: unsent messages are private too. */
export function clearOutgoing() {
  for (const list of Object.values(store.get())) for (const p of list) if (p.previewUrl) URL.revokeObjectURL(p.previewUrl);
  store.set({});
}

export const useOutgoing = () => useSyncExternalStore(store.subscribe, store.get);

/** Asks before closing the page while something typed here hasn't been delivered. */
export function useUnsentWarning() {
  const waiting = Object.keys(useOutgoing()).length > 0;
  useEffect(() => {
    if (!waiting) return;
    const warn = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [waiting]);
}
