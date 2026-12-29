import { useCallback, useEffect, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from './api.ts';
import { useLive } from './live.ts';
import { clearLocalData } from './localCache.ts';
import { Login } from './components/Login.tsx';
import { Icon } from './components/Icon.tsx';
import { Sidebar } from './components/Sidebar.tsx';
import { ThreadView } from './components/ThreadView.tsx';
import { Settings } from './components/Settings.tsx';
import { SendApprovals } from './components/SendApprovals.tsx';
import { NewMessage } from './components/NewMessage.tsx';
import { ErrorBoundary } from './components/ErrorBoundary.tsx';
import { ScheduledSheet } from './components/ScheduledSheet.tsx';
import { Shortcuts } from './components/Shortcuts.tsx';
import { Toaster } from './components/Toaster.tsx';
import { useUnsentWarning } from './outgoing.ts';

interface Route { tid: string | null; focus: number | null; compose: boolean }

/** #/t/p12 opens a conversation; #/t/p12/m/345 opens it at message 345; #/new starts a new one. */
function readHash(): Route {
  const m = location.hash.match(/^#\/t\/([pc]\d+)(?:\/m\/(\d+))?/);
  return { tid: m ? m[1] : null, focus: m?.[2] ? Number(m[2]) : null, compose: location.hash === '#/new' };
}

/** The unread total in the tab title and on the installed app's icon. Muted and archived chats don't count, as for notifications. */
function UnreadBadge() {
  const { data } = useQuery({ queryKey: ['threads', 'inbox'], queryFn: () => api.threads(false) });
  const unread = (data ?? []).reduce((n, t) => n + (t.muted ? 0 : t.unread), 0);
  useEffect(() => {
    document.title = unread ? `(${unread > 99 ? '99+' : unread}) Messages` : 'Messages';
    (unread ? navigator.setAppBadge?.(unread) : navigator.clearAppBadge?.())?.catch(() => {});
  }, [unread]);
  // Signed out: nothing private stays in the title or on the icon.
  useEffect(() => () => {
    document.title = 'Messages';
    navigator.clearAppBadge?.().catch(() => {});
  }, []);
  return null;
}

export function App() {
  const qc = useQueryClient();
  const me = useQuery({ queryKey: ['me'], queryFn: api.me, staleTime: Infinity });
  const [route, setRoute] = useState<Route>(readHash);
  const { tid, focus, compose } = route;
  const [settingsOpen, setSettingsOpen] = useState(() => location.hash === '#/settings');  // the desktop app links here
  const [scheduledOpen, setScheduledOpen] = useState(false);
  const [shortcutsOpen, setShortcutsOpen] = useState(false);
  const loggedIn = !!me.data?.loggedIn;

  useEffect(() => {
    const onHash = () => {
      setRoute(readHash());
      if (location.hash === '#/settings') setSettingsOpen(true);
    };
    // Session ended (or signed out elsewhere): drop what this device has stored, then show the login.
    const onLoggedOut = () => clearLocalData().finally(() => qc.invalidateQueries({ queryKey: ['me'] }));
    window.addEventListener('hashchange', onHash);
    window.addEventListener('mh:logged-out', onLoggedOut);
    return () => {
      window.removeEventListener('hashchange', onHash);
      window.removeEventListener('mh:logged-out', onLoggedOut);
    };
  }, [qc]);

  useLive(loggedIn, tid);
  useUnsentWarning();

  useEffect(() => {
    if (!loggedIn) return;
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key === '/') {
        e.preventDefault();
        setShortcutsOpen((o) => !o);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [loggedIn]);
  const closeSettings = useCallback(() => {
    setSettingsOpen(false);
    if (location.hash === '#/settings') location.hash = '#/';
  }, []);

  const open = (next: string | null, messageId?: number) => {
    location.hash = next ? `#/t/${next}${messageId ? `/m/${messageId}` : ''}` : '#/';
  };

  if (me.isPending) return <div className="boot" aria-busy="true" />;
  if (!loggedIn) {
    return <Login needsSetup={!!me.data?.needsSetup} onDone={() => qc.setQueryData(['me'], { loggedIn: true, needsSetup: false })} />;
  }

  return (
    <div className={`shell ${tid || compose ? 'has-thread' : ''}`}>
      <Sidebar activeTid={tid} composing={compose} onOpen={open} onNew={() => (location.hash = '#/new')} onSettings={() => setSettingsOpen(true)} onScheduled={() => setScheduledOpen(true)} />
      <main className="pane">
        <ErrorBoundary resetKey={compose ? 'new' : tid ?? ''}>
        {compose ? (
          <NewMessage onOpen={(next) => open(next)} onCancel={() => history.length > 1 ? history.back() : open(null)} />
        ) : tid ? (
          <ThreadView
            key={tid}
            tid={tid}
            focus={focus}
            onFocus={(id) => open(tid, id ?? undefined)}
            onBack={() => open(null)}
          />
        ) : (
          <div className="pane-empty">
            <div className="empty-state">
              <span className="empty-icon"><Icon name="chat" size={34} /></span>
              <h2>No conversation open</h2>
              <p>Choose one from the list, or start a new one.</p>
              <button className="pill-btn primary" onClick={() => (location.hash = '#/new')}>New message</button>
              <button className="link-btn" onClick={() => setShortcutsOpen(true)}>Keyboard shortcuts</button>
            </div>
          </div>
        )}
        </ErrorBoundary>
      </main>
      <SendApprovals />
      {settingsOpen && <Settings onClose={closeSettings} onShortcuts={() => { closeSettings(); setShortcutsOpen(true); }} />}
      {scheduledOpen && <ScheduledSheet onOpen={(next) => open(next)} onClose={() => setScheduledOpen(false)} />}
      {shortcutsOpen && <Shortcuts onClose={() => setShortcutsOpen(false)} />}
      <UnreadBadge />
      <Toaster />
    </div>
  );
}
