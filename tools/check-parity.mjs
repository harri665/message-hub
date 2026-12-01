// Checks that the desktop and iOS apps stay feature for feature alike (see FEATURES.md).
//
//   node tools/check-parity.mjs                     checks FEATURES.md only
//   node tools/check-parity.mjs --diff <base-ref>   also checks a change: if it touches the desktop or iOS app's code,
//                                                   it must touch the other app, or FEATURES.md, or say "parity: n/a"
//                                                   in PARITY_NOTE (the pull request's description, set by CI).
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const problems = [];

// ---------- FEATURES.md ----------
const md = fs.readFileSync(path.join(root, 'FEATURES.md'), 'utf8');
const lines = md.split('\n').filter((l) => l.startsWith('|'));
const header = lines[0]?.split('|').slice(1, -1).map((s) => s.trim().toLowerCase()) ?? [];
const col = (name) => header.indexOf(name);
for (const name of ['feature', 'web', 'desktop', 'ios', 'notes']) {
  if (col(name) < 0) problems.push(`FEATURES.md: the table needs a "${name}" column`);
}
const allowed = new Set(['yes', 'no', 'n/a', 'planned']);
const seen = new Set();
let rows = 0;
for (const line of lines.slice(2)) {
  const cells = line.split('|').slice(1, -1).map((s) => s.trim());
  const feature = cells[col('feature')];
  if (!feature) continue;
  rows++;
  if (seen.has(feature.toLowerCase())) problems.push(`FEATURES.md: "${feature}" is listed twice`);
  seen.add(feature.toLowerCase());
  const v = (name) => (cells[col(name)] ?? '').toLowerCase();
  for (const name of ['web', 'desktop', 'ios']) {
    if (!allowed.has(v(name))) problems.push(`FEATURES.md: "${feature}": ${name} is "${cells[col(name)] ?? ''}", not yes, no, n/a or planned`);
  }
  const d = v('desktop'), i = v('ios'), note = cells[col('notes')] ?? '';
  // A deliberate difference is spelled out: "Only on iOS: ..." or "Only on desktop: ...".
  const onlyIos = /^only on ios\b/i.test(note), onlyDesktop = /^only on desktop\b/i.test(note);
  if (d === 'yes' && !['yes', 'n/a'].includes(i) && !onlyDesktop) {
    problems.push(`"${feature}": the desktop app has it, the iOS app says "${i}". Add it to the iOS app (or start Notes with "Only on desktop:" and why)`);
  }
  if (i === 'yes' && !['yes', 'n/a'].includes(d) && !onlyIos) {
    problems.push(`"${feature}": the iOS app has it, the desktop app says "${d}". Add it to the desktop app (or start Notes with "Only on iOS:" and why)`);
  }
  if ((d === 'n/a' || i === 'n/a') && !note) problems.push(`"${feature}": n/a needs a note saying why`);
}
if (rows === 0) problems.push('FEATURES.md: no feature rows found');

// ---------- the change ----------
const diffAt = process.argv.indexOf('--diff');
if (diffAt > 0) {
  const base = process.argv[diffAt + 1];
  const files = execFileSync('git', ['diff', '--name-only', `${base}...HEAD`], { cwd: root, encoding: 'utf8' }).split('\n').filter(Boolean);
  // Code that decides what an app does. Platform glue, packaging and docs don't need a twin.
  const desktopCode = files.filter((f) => /^apps\/desktop\/(qml|src)\//.test(f) && !/platform_|updater|theme\.|glass/i.test(f));
  const iosCode = files.filter((f) => /^apps\/ios\/MessageHub\//.test(f) && !/Resources\//.test(f));
  const touchedFeatures = files.includes('FEATURES.md');
  const note = process.env.PARITY_NOTE ?? '';
  const waived = /parity:\s*n\/?a/i.test(note);
  const desktopOnly = desktopCode.length > 0 && iosCode.length === 0;
  const iosOnly = iosCode.length > 0 && desktopCode.length === 0;
  if ((desktopOnly || iosOnly) && !touchedFeatures && !waived) {
    const [changed, other] = desktopOnly ? ['desktop', 'iOS'] : ['iOS', 'desktop'];
    problems.push(
      `This change touches the ${changed} app (${(desktopOnly ? desktopCode : iosCode).slice(0, 5).join(', ')}) but not the ${other} app ` +
        `or FEATURES.md. Make the same change in the ${other} app (apps/${other === 'iOS' ? 'ios' : 'desktop'}), record the ` +
        `difference in FEATURES.md, or write "parity: n/a" in the pull request description if nothing a person can see changed.`,
    );
  }
  console.log(`Changed: ${desktopCode.length} desktop, ${iosCode.length} iOS files; FEATURES.md ${touchedFeatures ? 'changed' : 'unchanged'}${waived ? '; parity waived' : ''}.`);
}

if (problems.length) {
  for (const p of problems) console.error('parity: ' + p);
  process.exit(1);
}
console.log(`parity: ${rows} features, desktop and iOS match.`);
