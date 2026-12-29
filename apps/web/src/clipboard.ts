import { toast } from './toast.ts';

/** Copies text. The clipboard API only exists on https (and localhost), so the plain http LAN address uses the older way. */
export async function copyText(text: string): Promise<boolean> {
  try {
    if (navigator.clipboard) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    /* not allowed: try the older way */
  }
  const area = document.createElement('textarea');
  area.value = text;
  area.style.cssText = 'position:fixed;opacity:0';
  const before = document.activeElement as HTMLElement | null;
  document.body.append(area);
  area.select();
  let ok = false;
  try {
    ok = document.execCommand('copy');
  } catch {
    /* unsupported */
  }
  area.remove();
  before?.focus({ preventScroll: true });
  return ok;
}

export async function copyWithToast(text: string, done = 'Copied') {
  if (await copyText(text)) toast(done);
  else toast('Could not copy', { bad: true });
}
