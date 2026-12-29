// Pin, archive, mute and read state, used by the conversation list's menu, the header and the details panel.
import { useMemo } from 'react';
import { useQueryClient, type QueryClient } from '@tanstack/react-query';
import { api, type ThreadSummary } from './api.ts';
import { toast, toastError } from './toast.ts';

/** Changes a conversation in the loaded lists right away; the refetch that follows brings the hub's own answer. */
export function patchThread(qc: QueryClient, tid: string, change: Partial<ThreadSummary>) {
  for (const list of ['inbox', 'archived']) {
    qc.setQueryData<ThreadSummary[]>(['threads', list], (cur) => cur?.map((t) => (t.tid === tid ? { ...t, ...change } : t)));
  }
}

export function cachedThread(qc: QueryClient, tid: string) {
  for (const list of ['inbox', 'archived']) {
    const t = qc.getQueryData<ThreadSummary[]>(['threads', list])?.find((x) => x.tid === tid);
    if (t) return t;
  }
}

export function useThreadActions() {
  const qc = useQueryClient();
  return useMemo(() => {
    const refresh = (tid: string) =>
      Promise.all([qc.invalidateQueries({ queryKey: ['threads'] }), qc.invalidateQueries({ queryKey: ['thread', tid] })]);
    const run = async (tid: string, fn: () => Promise<unknown>, failed: string) => {
      try {
        await fn();
        return true;
      } catch (e) {
        toastError(e, failed);
        return false;
      } finally {
        await refresh(tid);
      }
    };
    const archive = async (tid: string, archived: boolean) => {
      if (await run(tid, () => api.archive(tid, archived), 'Could not change the archive setting')) {
        toast(archived ? 'Chat archived' : 'Chat unarchived', { action: { label: 'Undo', run: () => archive(tid, !archived) } });
      }
    };
    return {
      archive,
      pin: (tid: string, pinned: boolean) => run(tid, () => api.pinThread(tid, pinned), 'Could not change the pin'),
      mute: (tid: string, muted: boolean, hours: number | null = null) =>
        run(tid, () => api.mute(tid, muted, hours), 'Could not change the mute setting'),
      timeZone: (tid: string, timeZone: string | null) => run(tid, () => api.setTimeZone(tid, timeZone), 'Could not change the time zone'),
      read: (tid: string) => {
        patchThread(qc, tid, { unread: 0 });
        return run(tid, () => api.markRead(tid), 'Could not mark the chat as read');
      },
      /** An open conversation counts as read, so marking it unread also closes it. */
      unread: (tid: string) => {
        if (location.hash.startsWith(`#/t/${tid}`)) location.hash = '#/';
        return run(tid, () => api.markUnread(tid), 'Could not mark the chat as unread');
      },
    };
  }, [qc]);
}
