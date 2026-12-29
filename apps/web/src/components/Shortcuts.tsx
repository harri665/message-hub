import { useRef } from 'react';
import { useDialog } from '../useDialog.ts';

const mod = /Mac|iPhone|iPad/.test(navigator.platform) ? 'Cmd' : 'Ctrl';
const GROUPS: { title: string; keys: [string[], string][] }[] = [
  { title: 'Getting around', keys: [
    [[mod, 'K'], 'Search people and messages'],
    [['Alt', '↑'], 'Previous conversation'],
    [['Alt', '↓'], 'Next conversation'],
    [[mod, 'Alt', 'N'], 'New message'],
    [[mod, 'Shift', 'F'], 'Search in the open conversation'],
    [[mod, '/'], 'This list'],
  ] },
  { title: 'Writing', keys: [
    [['Enter'], 'Send (can be changed in Settings)'],
    [['Shift', 'Enter'], 'New line'],
    [[mod, 'Enter'], 'Send, whatever the setting'],
    [[':', 'name'], 'Insert an emoji by name'],
    [['Esc'], 'Cancel a reply'],
  ] },
  { title: 'Photos', keys: [[['←', '→'], 'Previous or next photo'], [['Esc'], 'Close']] },
];

export function Shortcuts({ onClose }: { onClose: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  useDialog(ref, onClose);
  return (
    <div className="backdrop" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div ref={ref} className="sheet glass" role="dialog" aria-modal="true" aria-labelledby="shortcuts-title">
        <header className="sheet-head">
          <h2 id="shortcuts-title">Keyboard shortcuts</h2>
          <button className="pill-btn" onClick={onClose}>Done</button>
        </header>
        {GROUPS.map((g) => (
          <section key={g.title}>
            <h3 className="group-title">{g.title}</h3>
            <div className="group">
              {g.keys.map(([keys, what]) => (
                <div key={what} className="group-row"><span>{what}</span><span className="keys">{keys.map((k) => <kbd key={k}>{k}</kbd>)}</span></div>
              ))}
            </div>
          </section>
        ))}
      </div>
    </div>
  );
}
