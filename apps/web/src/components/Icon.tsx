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
} as const;
export type IconName = keyof typeof PATHS;

export function Icon({ name, size = 18, filled }: { name: IconName; size?: number; filled?: boolean }) {
  return (
    <svg
      viewBox="0 0 24 24" width={size} height={size} aria-hidden="true" className="icon"
      fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"
    >
      <path d={PATHS[name]} />
    </svg>
  );
}
