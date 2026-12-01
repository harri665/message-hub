// Keeps the three apps (web, desktop for Linux/Windows, iOS) feature for feature alike. See FEATURES.md.
//
//   node tools/check-parity.mjs                     check FEATURES.md and the hub API coverage
//   node tools/check-parity.mjs --diff <base-ref>   also check a change: one that touches an app's code must touch the
//                                                   other two apps, or FEATURES.md, or say "parity: n/a" in
//                                                   PARITY_NOTE (the pull request's description, set by CI)
//   node tools/check-parity.mjs --api               print which app calls which hub route
//
// Three checks:
// 1. FEATURES.md: every row says yes / no / n/a / planned for each app. All three must say yes (or n/a with a reason)
//    unless the note starts with "Only on <apps>:" and says why. "planned" is allowed but listed as a gap.
// 2. Hub API coverage: every route the hub serves (read from apps/hub/src) must be called by every app, unless
//    tools/parity.json says why not. A new hub feature that one app never uses fails here: that is how the AI
//    features were missed in the desktop and iOS apps.
// 3. The change (with --diff): an app changed alone needs FEATURES.md or the other apps changed too.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const APPS = ['web', 'desktop', 'ios'];
const NAMES = { web: 'web', desktop: 'desktop', ios: 'iOS' };
const problems = [];
const gaps = [];

// ---------- 1. FEATURES.md ----------
const md = fs.readFileSync(path.join(root, 'FEATURES.md'), 'utf8');
const lines = md.split('\n').filter((l) => l.startsWith('|'));
const header = lines[0]?.split('|').slice(1, -1).map((s) => s.trim().toLowerCase()) ?? [];
const col = (name) => header.indexOf(name);
for (const name of ['feature', ...APPS, 'notes']) if (col(name) < 0) problems.push(`FEATURES.md: the table needs a "${name}" column`);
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
  const note = cells[col('notes')] ?? '';
  const v = Object.fromEntries(APPS.map((a) => [a, (cells[col(a)] ?? '').toLowerCase()]));
  for (const a of APPS) {
    if (!allowed.has(v[a])) problems.push(`FEATURES.md: "${feature}": ${NAMES[a]} is "${cells[col(a)] ?? ''}", not yes, no, n/a or planned`);
  }
  // "Only on desktop and iOS: why" names the apps that may have it while the others don't.
  const only = note.match(/^only on ([^:]+):/i)?.[1].toLowerCase();
  const onlyApps = only ? APPS.filter((a) => only.includes(NAMES[a].toLowerCase()) || (a === 'ios' && only.includes('ios'))) : null;
  const has = APPS.filter((a) => v[a] === 'yes');
  for (const a of APPS) {
    if (v[a] === 'n/a' && !note) problems.push(`"${feature}": ${NAMES[a]} is n/a; the note must say why`);
    if (v[a] === 'planned') gaps.push(`${NAMES[a]}: ${feature}`);
    if (v[a] !== 'no' || has.length === 0) continue;
    if (onlyApps && has.every((h) => onlyApps.includes(h)) && !onlyApps.includes(a)) continue;
    problems.push(
      `"${feature}": ${has.map((h) => NAMES[h]).join(' and ')} ${has.length > 1 ? 'have' : 'has'} it, ${NAMES[a]} says "no". ` +
        `Build it in ${NAMES[a]}, mark it "planned", or start the note with "Only on ${has.map((h) => NAMES[h]).join(' and ')}:" and why.`,
    );
  }
}
if (rows === 0) problems.push('FEATURES.md: no feature rows found');

// ---------- 2. Hub API coverage ----------
function walk(dir, exts, skip = () => false) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) { if (!['node_modules', 'build', 'dist'].includes(e.name)) out.push(...walk(p, exts, skip)); }
    else if (exts.some((x) => e.name.endsWith(x)) && !skip(p)) out.push(p);
  }
  return out;
}
// Comments don't call anything: drop /* */ blocks and // lines (not the // in "https://").
const stripComments = (t) => t.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|\s)\/\/.*$/gm, '$1');
const read = (files) => files.map((f) => ({ file: path.relative(root, f), text: stripComments(fs.readFileSync(f, 'utf8')) }));

/** Routes the hub serves, as "METHOD /api/path/:param". */
function hubRoutes() {
  const routes = new Set();
  for (const { text } of read(walk(path.join(root, 'apps/hub/src'), ['.ts'], (p) => p.endsWith('.test.ts')))) {
    const re = /\.(get|post|put|patch|delete)(?:<[\s\S]*?>)?\(\s*(['`])(\/api\/[^'`]*)\2/g;
    for (const m of text.matchAll(re)) {
      const method = m[1].toUpperCase();
      let route = m[3];
      if (route.includes('${')) {
        // for (const [action, x] of [['pin', true], ['unpin', false]]) r.post(`/api/threads/:tid/${action}`)
        const before = text.slice(Math.max(0, m.index - 400), m.index);
        const loop = [...before.matchAll(/for \(const \[(\w+)[^\]]*\] of (\[[^\n]*\])/g)].pop();
        if (!loop) { problems.push(`hub: can't read route ${route}`); continue; }
        for (const [, value] of loop[2].matchAll(/\[\s*'([\w-]+)'/g)) routes.add(`${method} ${route.replace('${' + loop[1] + '}', value)}`);
        continue;
      }
      routes.add(`${method} ${route}`);
    }
  }
  return [...routes].sort((a, b) => a.split(' ')[1].localeCompare(b.split(' ')[1]) || a.localeCompare(b));
}

const appCode = {
  web: read(walk(path.join(root, 'apps/web/src'), ['.ts', '.tsx'])),
  desktop: read([...walk(path.join(root, 'apps/desktop/src'), ['.cpp', '.h']), ...walk(path.join(root, 'apps/desktop/qml'), ['.qml'])]),
  // The demo hub answers routes itself; it says nothing about what the app calls.
  ios: read(walk(path.join(root, 'apps/ios/MessageHub'), ['.swift'], (p) => p.endsWith('DemoHub.swift'))),
};

const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
// Where a route's parameter goes in each language: `${x}` (TS), \(x) (Swift), %1 / " + x (C++/QML).
const INTERP = String.raw`(?:\$\{|\\\(|%\d|["'\`]\s*\+)`;

/** Does this app's code call the route? Same file must hold the path's fixed start and its fixed parts after a parameter. */
function calls(app, route) {
  const p = route.split(' ')[1];
  const segs = p.split('/');
  const firstParam = segs.findIndex((s) => s.startsWith(':'));
  if (firstParam < 0) {
    const re = new RegExp(esc(p) + `(?![\\w/-])`);
    return appCode[app].some((f) => re.test(f.text));
  }
  const prefix = segs.slice(0, firstParam).join('/') + '/';
  const tail = segs.slice(firstParam + 1).filter((s) => !s.startsWith(':'));
  const prefixRe = new RegExp(esc(prefix) + INTERP);
  return appCode[app].some((f) => {
    if (!prefixRe.test(f.text)) return false;
    // A fixed part after the parameter: "/pin", '/pin', "pin" (as in pin ? "pin" : "unpin").
    return tail.every((t) => new RegExp(`(?:/${esc(t)}(?![\\w-])|["'\`]${esc(t)}["'\`])`).test(f.text));
  });
}

const parity = JSON.parse(fs.readFileSync(path.join(root, 'tools/parity.json'), 'utf8'));
const routes = hubRoutes();
const exemptFor = (app, route) => parity.notCalled?.[route]?.[app] ?? parity.notCalled?.[route]?.all;
const table = [];
for (const route of routes) {
  const row = { route };
  for (const app of APPS) {
    const used = calls(app, route);
    const why = exemptFor(app, route);
    row[app] = used ? 'calls' : why ? 'exempt' : 'MISSING';
    if (!used && !why) {
      problems.push(`API: ${NAMES[app]} never calls ${route}. Use it in ${NAMES[app]}, or say why not in tools/parity.json "notCalled".`);
    }
  }
  table.push(row);
}
for (const route of Object.keys(parity.notCalled ?? {})) {
  if (!routes.includes(route)) problems.push(`tools/parity.json: ${route} is not a hub route any more; remove it`);
}
if (process.argv.includes('--api')) {
  const w = Math.max(...routes.map((r) => r.length));
  console.log('route'.padEnd(w), ...APPS.map((a) => NAMES[a].padEnd(8)));
  for (const r of table) console.log(r.route.padEnd(w), ...APPS.map((a) => r[a].padEnd(8)));
}

// ---------- 3. The change ----------
const diffAt = process.argv.indexOf('--diff');
if (diffAt > 0) {
  const base = process.argv[diffAt + 1];
  const files = execFileSync('git', ['diff', '--name-only', `${base}...HEAD`], { cwd: root, encoding: 'utf8' }).split('\n').filter(Boolean);
  // Code that decides what an app does. Platform glue, packaging, styling and docs don't need a twin.
  const changed = {
    web: files.filter((f) => /^apps\/web\/src\/.*\.(ts|tsx)$/.test(f) && !/\.css$/.test(f)),
    desktop: files.filter((f) => /^apps\/desktop\/(qml|src)\//.test(f) && !/platform_|updater|theme\.|glass/i.test(f)),
    ios: files.filter((f) => /^apps\/ios\/MessageHub\//.test(f) && !/Resources\/|DemoHub/.test(f)),
  };
  const touched = APPS.filter((a) => changed[a].length);
  const waived = /parity:\s*n\/?a/i.test(process.env.PARITY_NOTE ?? '');
  if (touched.length && touched.length < APPS.length && !files.includes('FEATURES.md') && !waived) {
    const missing = APPS.filter((a) => !touched.includes(a)).map((a) => NAMES[a]);
    problems.push(
      `This change touches the ${touched.map((a) => NAMES[a]).join(' and ')} app (${touched.flatMap((a) => changed[a]).slice(0, 4).join(', ')}) ` +
        `but not ${missing.join(' or ')}. Make the same change there, record the difference in FEATURES.md, or write ` +
        `"parity: n/a" in the pull request description if nothing a person can see changed.`,
    );
  }
  console.log(`Changed: ${APPS.map((a) => `${changed[a].length} ${NAMES[a]}`).join(', ')}; FEATURES.md ${files.includes('FEATURES.md') ? 'changed' : 'unchanged'}${waived ? '; waived' : ''}.`);
}

if (gaps.length) console.log(`Planned (not built yet):\n  ${gaps.join('\n  ')}`);
if (problems.length) {
  for (const p of problems) console.error('parity: ' + p);
  process.exit(1);
}
console.log(`parity: ${rows} features and ${routes.length} hub routes; web, desktop and iOS match.`);
