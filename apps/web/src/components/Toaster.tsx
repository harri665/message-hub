import { dismissToast, useToasts } from '../toast.ts';

export function Toaster() {
  const toasts = useToasts();
  return (
    <div className="toasts" role="status" aria-live="polite">
      {toasts.map((t) => (
        <div key={t.id} className={`toast glass ${t.bad ? 'bad' : ''}`}>
          <span>{t.text}</span>
          {t.action && <button className="pill-btn" onClick={() => { dismissToast(t.id); t.action!.run(); }}>{t.action.label}</button>}
        </div>
      ))}
    </div>
  );
}
