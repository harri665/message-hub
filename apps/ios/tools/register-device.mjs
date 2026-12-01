// Registers an iPhone with the Apple Developer account, so the CI's preview build (signed ad hoc) installs on it.
// Needs the same App Store Connect API key the CI uses:
//   ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_KEY_P8_FILE=~/AuthKey_XXXX.p8 node apps/ios/tools/register-device.mjs [udid] [name]
// Without a udid it uses the phone plugged into this computer (idevice_id). Registering an already known phone is fine.
// The next CI build after a new phone is registered includes it in its profile.
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';

const env = (k) => {
  const v = process.env[k];
  if (!v) { console.error(`Set ${k}`); process.exit(2); }
  return v;
};
const keyId = env('ASC_KEY_ID');
const issuer = env('ASC_ISSUER_ID');
const keyFile = env('ASC_KEY_P8_FILE').replace(/^~/, os.homedir());

let udid = process.argv[2];
let name = process.argv[3];
if (!udid) {
  udid = execFileSync('idevice_id', ['-l'], { encoding: 'utf8' }).trim().split('\n')[0];
  if (!udid) { console.error('No phone found: plug it in and unlock it, or pass the UDID.'); process.exit(2); }
}
if (!name) {
  try { name = execFileSync('idevice_name', ['-u', udid], { encoding: 'utf8' }).trim(); } catch { name = 'iPhone'; }
}

const b64 = (x) => Buffer.from(typeof x === 'string' ? x : JSON.stringify(x)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const head = b64({ alg: 'ES256', kid: keyId, typ: 'JWT' });
const body = b64({ iss: issuer, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' });
const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key: fs.readFileSync(keyFile, 'utf8'), dsaEncoding: 'ieee-p1363' });
const jwt = `${head}.${body}.${sig.toString('base64url')}`;

const res = await fetch('https://api.appstoreconnect.apple.com/v1/devices', {
  method: 'POST',
  headers: { authorization: `Bearer ${jwt}`, 'content-type': 'application/json' },
  body: JSON.stringify({ data: { type: 'devices', attributes: { name, udid, platform: 'IOS' } } }),
});
const text = await res.text();
if (res.ok) {
  console.log(`Registered ${name} (${udid}).`);
} else if (res.status === 409 && /already exists|ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE/i.test(text)) {
  console.log(`${name} (${udid}) is already registered.`);
} else {
  console.error(`Apple answered ${res.status}: ${text}`);
  process.exit(1);
}
