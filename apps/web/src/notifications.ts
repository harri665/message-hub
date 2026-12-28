/** Notifications need https (or localhost) and the browser's permission. */
export const notificationState = (): NotificationPermission | 'insecure' | 'unsupported' =>
  !window.isSecureContext ? 'insecure' : !('Notification' in window) ? 'unsupported' : Notification.permission;

/**
 * Shows a notification; clicking it opens the conversation. It goes through the service worker when there is one,
 * because phones refuse notifications made directly by a page (Chrome on Android throws).
 */
export async function showNotification(title: string, body: string, tag: string, tid?: string) {
  if (notificationState() !== 'granted') return;
  const options = { body, tag, icon: '/icons/icon-192.png' };
  try {
    const reg = await navigator.serviceWorker?.getRegistration();
    if (reg?.active) return await reg.showNotification(title, { ...options, data: { tid } });
    const n = new Notification(title, options);
    n.onclick = () => {
      window.focus();
      if (tid) location.hash = `#/t/${tid}`;
      n.close();
    };
  } catch {
    /* a missed notification must not break live updates */
  }
}

/** The service worker focuses this window on a click and passes the conversation to open. */
export function listenForNotificationClicks() {
  navigator.serviceWorker?.addEventListener('message', (e) => {
    const tid = e.data?.type === 'open' ? String(e.data.tid ?? '') : '';
    if (/^[pc]\d+$/.test(tid)) location.hash = `#/t/${tid}`;
  });
}
