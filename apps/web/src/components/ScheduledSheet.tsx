import { useRef, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { api, SERVICE_LABEL, type Scheduled } from '../api.ts';
import { sendsLabel } from '../format.ts';
import { toast, toastError } from '../toast.ts';
import { useDialog } from '../useDialog.ts';

export const useAllScheduled = () => useQuery({ queryKey: ['scheduled', 'all'], queryFn: api.allScheduled, refetchInterval: 5 * 60_000 });

/** Every message waiting to be sent, across all conversations. */
export function ScheduledSheet({ onOpen, onClose }: { onOpen: (tid: string) => void; onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const qc = useQueryClient();
  const list = useAllScheduled();
  const [busy, setBusy] = useState<number | null>(null);
  useDialog(ref, onClose);
  const run = async (s: Scheduled, fn: () => Promise<unknown>, done: string) => {
    setBusy(s.id);
    try {
      await fn();
      toast(done);
    } catch (e) {
      toastError(e, 'That did not work');
    } finally {
      setBusy(null);
      qc.invalidateQueries({ queryKey: ['scheduled'] });
      qc.invalidateQueries({ queryKey: ['messages', s.tid] });
    }
  };
  const items = [...(list.data ?? [])].sort((a, b) => a.sendAt.localeCompare(b.sendAt));
  return (
    <div className="backdrop" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div ref={ref} className="sheet glass" role="dialog" aria-modal="true" aria-labelledby="scheduled-title">
        <header className="sheet-head">
          <h2 id="scheduled-title">Scheduled messages</h2>
          <button className="pill-btn" onClick={onClose}>Done</button>
        </header>
        {list.isError && <p className="form-error">{list.error.message}</p>}
        {list.data && !items.length && <p className="list-note">Nothing is scheduled. Write a message and choose the clock to send it later.</p>}
        {items.map((s) => (
          <div key={s.id} className="approval">
            <div className="approval-to">To {s.threadTitle ?? 'Unknown'} <span className="value">{SERVICE_LABEL[s.service]}</span></div>
            <p className="approval-text">{s.text}</p>
            <p className={`note ${s.status === 'failed' ? 'form-error' : ''}`}>
              {s.status === 'failed' ? s.error || 'Not sent' : s.status === 'sending' ? 'Sending' : `Sends ${sendsLabel(s.sendAt)}`}
            </p>
            <div className="approval-actions">
              <button className="pill-btn danger" disabled={busy === s.id || s.status === 'sending'} onClick={() => run(s, () => api.cancelScheduled(s.id), 'Scheduled message cancelled')}>
                {s.status === 'failed' ? 'Discard' : 'Cancel message'}
              </button>
              <button className="pill-btn" disabled={busy === s.id || s.status === 'sending'} onClick={() => run(s, () => api.sendScheduledNow(s.id), 'Sent')}>Send now</button>
              <button className="pill-btn primary" onClick={() => { onClose(); onOpen(s.tid); }}>Open chat</button>
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}
