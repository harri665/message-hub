import { useRef, useState } from 'react';
import { Icon } from './Icon.tsx';

const RATES = [1, 1.5, 2];
const mmss = (s: number) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;

/** Plays a voice message, with a position slider and speed. The file loads only when Play is pressed. */
export function VoicePlayer({ src }: { src: string }) {
  const audio = useRef<HTMLAudioElement>(null);
  const [playing, setPlaying] = useState(false);
  const [at, setAt] = useState(0);
  const [length, setLength] = useState(0);
  const [rate, setRate] = useState(1);
  const [failed, setFailed] = useState(false);
  if (failed) {
    return (
      <a className="att-file" href={src} download>
        <span className="att-name">Voice message</span>
        <span className="att-size">This browser can't play it. Download it instead.</span>
      </a>
    );
  }
  const toggle = () => {
    const a = audio.current;
    if (!a) return;
    if (!a.paused) return a.pause();
    // One voice message at a time.
    for (const other of document.querySelectorAll('audio')) if (other !== a) other.pause();
    a.playbackRate = rate;
    // A rejection from pausing while it loads is not a failure; real ones arrive as the error event.
    a.play().catch(() => setPlaying(false));
  };
  const nextRate = () => {
    const r = RATES[(RATES.indexOf(rate) + 1) % RATES.length];
    setRate(r);
    if (audio.current) audio.current.playbackRate = r;
  };
  return (
    <div className="voice">
      <audio
        ref={audio}
        src={src}
        preload="none"
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
        onEnded={() => { setPlaying(false); setAt(0); if (audio.current) audio.current.currentTime = 0; }}
        onTimeUpdate={(e) => setAt(e.currentTarget.currentTime)}
        // Recordings made in a browser report an endless length until they have been played through.
        onDurationChange={(e) => setLength(Number.isFinite(e.currentTarget.duration) ? e.currentTarget.duration : 0)}
        onError={() => setFailed(true)}
      />
      <button type="button" className="voice-play" onClick={toggle} aria-label={playing ? 'Pause voice message' : 'Play voice message'}>
        <Icon name={playing ? 'pause' : 'play'} size={16} filled={!playing} />
      </button>
      <input
        type="range"
        min={0}
        max={length || 1}
        step={0.1}
        value={Math.min(at, length || 1)}
        disabled={!length}
        onChange={(e) => { const t = Number(e.target.value); setAt(t); if (audio.current) audio.current.currentTime = t; }}
        aria-label="Position"
        aria-valuetext={mmss(at)}
      />
      <span className="voice-time">{length || at ? mmss(playing || at ? at : length) : 'Voice'}</span>
      <button type="button" className="voice-rate" onClick={nextRate} aria-label={`Speed ${rate}x`}>{rate}x</button>
    </div>
  );
}
