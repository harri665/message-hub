import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { PersistQueryClientProvider } from '@tanstack/react-query-persist-client';
import { App } from './App.tsx';
import { persistOptions, queryClient } from './localCache.ts';
import { startPrefs } from './prefs.ts';
import { ErrorBoundary } from './components/ErrorBoundary.tsx';
import './styles.css';

startPrefs();

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <PersistQueryClientProvider client={queryClient} persistOptions={persistOptions}>
      <ErrorBoundary><App /></ErrorBoundary>
    </PersistQueryClientProvider>
  </StrictMode>,
);

if ('serviceWorker' in navigator && import.meta.env.PROD) {
  navigator.serviceWorker.register('/sw.js').catch(() => {});
}
