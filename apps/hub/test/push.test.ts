import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import { test } from 'node:test';

process.env.DATABASE_URL ??= 'postgres://unused:unused@127.0.0.1:1/unused';
const { apnsHost, buildPayload, isDeadToken, isEnvironment, makeJwt, normalizeToken, notificationText, oneLine } = await import('../src/push.ts');

const base = { sender_name: 'Ana Lopez', is_group: false, title: null, body: 'hi', has_attachment: false };

test('notificationText: sender, or sender in a named group', () => {
  assert.deepEqual(notificationText(base), { title: 'Ana Lopez', body: 'hi' });
  assert.equal(notificationText({ ...base, is_group: true, title: 'Ski Trip' }).title, 'Ana Lopez in Ski Trip');
  assert.equal(notificationText({ ...base, is_group: true, title: null }).title, 'Ana Lopez');
  assert.equal(notificationText({ ...base, is_group: true, title: '  ' }).title, 'Ana Lopez');
  assert.equal(notificationText({ ...base, sender_name: null }).title, 'Someone');
  assert.equal(notificationText({ ...base, sender_name: '' }).title, 'Someone');
});

test('notificationText: one line, attachment markers gone, attachments without text', () => {
  assert.equal(notificationText({ ...base, body: 'line one\n\n  line   two' }).body, 'line one line two');
  assert.equal(notificationText({ ...base, body: '￼', has_attachment: true }).body, 'Sent an attachment');
  assert.equal(notificationText({ ...base, body: null, has_attachment: true }).body, 'Sent an attachment');
  assert.equal(notificationText({ ...base, body: '￼look', has_attachment: true }).body, 'look');
  assert.equal(notificationText({ ...base, body: '', has_attachment: false }).body, '');
});

test('oneLine shortens to 300 characters with an ellipsis', () => {
  assert.equal(oneLine('a'.repeat(300)), 'a'.repeat(300));
  assert.equal(oneLine('a'.repeat(301)), 'a'.repeat(300) + '…');
  assert.equal(oneLine(undefined), '');
});

test('buildPayload', () => {
  assert.deepEqual(buildPayload({ title: 'Ana', body: 'hi' }, 'p12', 3), {
    aps: { alert: { title: 'Ana', body: 'hi' }, sound: 'default', badge: 3, 'thread-id': 'p12', category: 'message', 'mutable-content': 1 },
    tid: 'p12',
  });
});

test('device tokens and environments', () => {
  const t = 'AB'.repeat(32);
  assert.equal(normalizeToken(t), t.toLowerCase());
  assert.equal(normalizeToken(` ${t} `), t.toLowerCase());
  assert.equal(normalizeToken('ab'.repeat(31)), null);   // 62 characters: too short
  assert.equal(normalizeToken('a'.repeat(201)), null);
  assert.equal(normalizeToken('g'.repeat(64)), null);
  assert.equal(normalizeToken(42), null);
  assert.equal(isEnvironment('sandbox'), true);
  assert.equal(isEnvironment('production'), true);
  assert.equal(isEnvironment('dev'), false);
  assert.equal(apnsHost('production'), 'api.push.apple.com');
  assert.equal(apnsHost('sandbox'), 'api.sandbox.push.apple.com');
});

test('dead tokens are only the ones Apple says will never work', () => {
  assert.equal(isDeadToken(410, 'Unregistered'), true);
  assert.equal(isDeadToken(400, 'BadDeviceToken'), true);
  assert.equal(isDeadToken(400, 'DeviceTokenNotForTopic'), true);
  assert.equal(isDeadToken(400, 'TopicDisallowed'), false);
  assert.equal(isDeadToken(403, 'InvalidProviderToken'), false);
  assert.equal(isDeadToken(500, undefined), false);
});

test('makeJwt: ES256 header with kid, iss/iat claims, a valid P-256 signature', () => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const pem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();  // the .p8 format
  for (const key of [privateKey, pem]) {
    const jwt = makeJwt(key, 'KEY123', 'TEAM456', 1_700_000_000);
    const [h, c, s] = jwt.split('.');
    assert.deepEqual(JSON.parse(Buffer.from(h, 'base64url').toString()), { alg: 'ES256', kid: 'KEY123' });
    assert.deepEqual(JSON.parse(Buffer.from(c, 'base64url').toString()), { iss: 'TEAM456', iat: 1_700_000_000 });
    const sig = Buffer.from(s, 'base64url');
    assert.equal(sig.length, 64);  // raw r||s, as JWS wants, not DER
    assert.equal(verify('sha256', Buffer.from(`${h}.${c}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, sig), true);
  }
});
