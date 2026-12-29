/** Line icons on a 24 px grid, matching the desktop app's. They take the text colour. */
const PATHS = {
  plus: 'M12 5v14M5 12h14',
  up: 'M12 19V5.5M5.8 11.5 12 5.2l6.2 6.3',
  down: 'M12 5v13.5M5.8 12.5 12 18.8l6.2-6.3',
  back: 'M15 4.5 7.5 12l7.5 7.5',
  forward: 'M9 4.5 16.5 12 9 19.5',
  close: 'M6 6l12 12M18 6 6 18',
  search: 'M10.5 17.5a7 7 0 1 0 0-14 7 7 0 0 0 0 14ZM15.7 15.7 21 21',
  smile: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18ZM8.3 14.2c.9 1.3 2.2 2 3.7 2s2.8-.7 3.7-2M9 9.5v.6M15 9.5v.6',
  mic: 'M12 3a3 3 0 0 0-3 3v5a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3ZM5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21',
  clock: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18ZM12 7v5l3.4 2',
  sparkle: 'M12 3.5l1.9 6.6 6.6 1.9-6.6 1.9L12 20.5l-1.9-6.6L3.5 12l6.6-1.9L12 3.5Z',
  reply: 'M9.5 5.5 3.8 11.2l5.7 5.7M4 11.2h9.5c4 0 6.7 2.3 6.7 7',
  download: 'M12 4v11M7 10.5l5 5 5-5M5 20h14',
  info: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18ZM12 11v5.5M12 7.6v.2',
  play: 'M8 5.2v13.6L19 12 8 5.2Z',
  pause: 'M8.5 5.5v13M15.5 5.5v13',
  file: 'M6 3h8l4.5 4.5V21H6V3ZM14 3v4.5h4.5',
  gear: 'M12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4ZM10.4 3h3.2l.5 2.6 1.7.7 2.2-1.5 2.2 2.2-1.5 2.2.7 1.7 2.6.5v3.2l-2.6.5-.7 1.7 1.5 2.2-2.2 2.2-2.2-1.5-1.7.7-.5 2.6h-3.2l-.5-2.6-1.7-.7-2.2 1.5-2.2-2.2 1.5-2.2-.7-1.7-2.6-.5v-3.2l2.6-.5.7-1.7-1.5-2.2L6 4.8l2.2 1.5 1.7-.7.5-2.6Z',
  archive: 'M3 4.5h18v4.5H3V4.5ZM4.8 9v10.5h14.4V9M9.8 13h4.4',
  pin: 'M8.5 3.5h7M9.5 3.5v6L6 14h12l-3.5-4.5v-6M12 14v7',
  bell: 'M4 17h16l-2.2-3.2V10a5.8 5.8 0 0 0-11.6 0v3.8L4 17ZM9.8 20.3c1.3 1 3.1 1 4.4 0',
  muted: 'M8.3 5.5A5.8 5.8 0 0 1 17.8 10v3.8M6.2 9.5v4.3L4 17h12.5M9.8 20.3c1.3 1 3.1 1 4.4 0M3.5 3.5l17 17',
  copy: 'M8.7 8.7h12v12h-12v-12ZM8.7 15.3H3.3V3.3h12v5.4',
  link: 'M10 14a4.2 4.2 0 0 0 6 0l3.3-3.3a4.2 4.2 0 0 0-6-6L12 6M14 10a4.2 4.2 0 0 0-6 0l-3.3 3.3a4.2 4.2 0 0 0 6 6L12 18',
  check: 'M4.5 12.8 9.8 18 19.5 6',
  unread: 'M12 16.5a4.5 4.5 0 1 0 0-9 4.5 4.5 0 0 0 0 9Z',
  more: 'M4.7 12a.8.8 0 1 0 1.6 0 .8.8 0 1 0-1.6 0M11.2 12a.8.8 0 1 0 1.6 0 .8.8 0 1 0-1.6 0M17.7 12a.8.8 0 1 0 1.6 0 .8.8 0 1 0-1.6 0',
  chat: 'M7.5 17.3 5.8 21.5l5.7-3.6c12.4.4 12.4-15 .5-15-11.5 0-12 10.7-4.5 14.4Z',
} as const;
export type IconName = keyof typeof PATHS;

export function Icon({ name, size = 18, filled }: { name: IconName; size?: number; filled?: boolean }) {
  return (
    <svg
      viewBox="0 0 24 24" width={size} height={size} aria-hidden="true" className="icon"
      fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"
    >
      <path d={PATHS[name]} />
    </svg>
  );
}
