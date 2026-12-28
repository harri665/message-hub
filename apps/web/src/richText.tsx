import { Fragment, type ReactNode } from 'react';

const LINK = /(https?:\/\/[^\s<]+[^\s<.,:;"')\]]|\bwww\.[^\s<]+\.[^\s<]*[^\s<.,:;"')\]]|[\w.+-]+@[\w-]+(?:\.[\w-]+)+)/g;
/** WhatsApp's *bold*, _italic_ and ~strikethrough~: the marks hug the text and stand apart from the words around them. */
const STYLED = /(?<![\p{L}\p{N}])([*_~])(?![\s*_~])([^\n]*?[^\s])\1(?![\p{L}\p{N}])/u;
const CODE = /(```[\s\S]+?```|`[^`\n]+`)/g;
const TAG = { '*': 'strong', _: 'em', '~': 's' } as const;

/** A long link is shown shortened ("example.com/some/long/pa..."); the whole address stays in the href and tooltip. */
function shortLink(url: string) {
  const t = url.replace(/^https?:\/\/(www\.)?/i, '').replace(/\/$/, '');
  return t.length > 48 ? `${t.slice(0, 46)}…` : t;
}

function styled(text: string): ReactNode {
  const m = text.match(STYLED);
  if (!m) return text;
  const Tag = TAG[m[1] as keyof typeof TAG];
  return (
    <>
      {text.slice(0, m.index)}
      <Tag>{styled(m[2])}</Tag>
      {styled(text.slice(m.index! + m[0].length))}
    </>
  );
}

function linked(text: string, whatsapp: boolean): ReactNode {
  return text.split(LINK).map((part, i) => {
    if (i % 2 === 0) return <Fragment key={i}>{whatsapp ? styled(part) : part}</Fragment>;
    const mail = !/^(https?:|www\.)/i.test(part);
    const href = mail ? `mailto:${part}` : part.startsWith('http') ? part : `https://${part}`;
    return <a key={i} href={href} target="_blank" rel="noreferrer noopener" title={part}>{mail ? part : shortLink(part)}</a>;
  });
}

/** A message's text with its links and, for WhatsApp (iMessage has no such marks), its formatting. */
export function RichText({ text, whatsapp }: { text: string; whatsapp: boolean }) {
  if (!whatsapp) return <>{linked(text, false)}</>;
  return (
    <>
      {text.split(CODE).map((part, i) =>
        i % 2 === 1 ? <code key={i}>{part.replace(/^`+|`+$/g, '')}</code> : <Fragment key={i}>{linked(part, true)}</Fragment>,
      )}
    </>
  );
}

const segmenter = typeof Intl.Segmenter === 'function' ? new Intl.Segmenter() : null;

/** One to three emoji and nothing else: shown large and without a bubble, as on the phone. */
export function isJumboEmoji(text: string) {
  const t = text.replace(/\s/g, '');
  if (!segmenter || !t || t.length > 40) return false;
  const chars = [...segmenter.segment(t)];
  return chars.length <= 3 && chars.every((c) => /^(\p{Emoji_Presentation}|\p{Extended_Pictographic}\uFE0F|\p{Regional_Indicator}{2})/u.test(c.segment));
}
