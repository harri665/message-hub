// Push notifications for the iPhone app through Apple's push service (APNs). The app registers its device token after
// sign-in (POST /api/push/devices); every new incoming message in a chat that isn't muted or archived is then pushed to
// each registered phone, so notifications arrive while the app is closed. The title and text are built exactly as the
// desktop and iPhone apps build their own notifications (Hub::notify in apps/desktop/src/hub.cpp).
//
// Token-based auth: an ES256 JWT signed with the team's .p8 key (APNS_KEY / APNS_KEY_FILE, APNS_KEY_ID, APNS_TEAM_ID),
// refreshed every 50 minutes (Apple accepts one for an hour). One HTTP/2 connection per APNs host is kept and reused.
// Off unless those settings are present; the routes still accept registrations so turning it on later just works.
import { createPrivateKey, sign, type KeyObject } from 'node:crypto';
import http2 from 'node:http2';
import type { FastifyInstance } from 'fastify';
import { config, pushEnabled } from './config.js';
import { q, q1 } from './db.js';
import { bus, type LiveEvent } from './store.js';

type Log = { info: (o: any, m?: string) => void; warn: (o: any, m?: string) => void; error: (o: any, m?: string) => void };
export type PushEnvironment = 'sandbox' | 'production';

interface DeviceRow { token: string; environment: PushEnvironment; bundle_id: string | null }

export interface MessagePreview {
  sender_name: string | null;
  is_group: boolean;
  title: string | null;
  body: string | null;
  has_attachment: boolean;
}

// ---------- pure helpers (exported for tests) ----------

/** An APNs device token: hex, 64 characters today, up to 200 allowed for the future. Returned lower-case, or null. */
export function normalizeToken(token: unknown): string | null {
  if (typeof token !== 'string') return null;
  const t = token.trim().toLowerCase();
  return /^[0-9a-f]{64,200}$/.test(t) ? t : null;
}

export function isEnvironment(v: unknown): v is PushEnvironment {
  return v === 'sandbox' || v === 'production';
}

export function apnsHost(env: PushEnvironment) {
  return env === 'production' ? 'api.push.apple.com' : 'api.sandbox.push.apple.com';
}

/** One line: U+FFFC (iMessage's attachment marker) removed, whitespace collapsed, at most `max` characters. */
export function oneLine(s: string | null | undefined, max = 300): string {
  const t = (s ?? '').replace(/￼/g, '').replace(/\s+/g, ' ').trim();
  return t.length > max ? t.slice(0, max) + '…' : t;
}

/** "Ana", or "Ana in Ski Trip" for a named group; the text, or "Sent an attachment" for a photo with no words. */
export function notificationText(p: MessagePreview): { title: string; body: string } {
  const who = p.sender_name?.trim() || 'Someone';
  const title = p.is_group && p.title?.trim() ? `${who} in ${p.title.trim()}` : who;
  let body = oneLine(p.body);
  if (!body && p.has_attachment) body = 'Sent an attachment';
  return { title, body };
}

export function buildPayload(text: { title: string; body: string }, tid: string, badge: number) {
  return {
    aps: {
      alert: { title: text.title, body: text.body },
      sound: 'default',
      badge,
      'thread-id': tid,
      category: 'message',
      'mutable-content': 1,
    },
    tid,
  };
}

const b64url = (b: Buffer | string) => Buffer.from(b).toString('base64url');

/** The provider token: header {alg: ES256, kid}, claims {iss: team id, iat}, signed with the .p8 key. */
export function makeJwt(key: KeyObject | string, keyId: string, teamId: string, iat = Math.floor(Date.now() / 1000)): string {
  const head = b64url(JSON.stringify({ alg: 'ES256', kid: keyId }));
  const claims = b64url(JSON.stringify({ iss: teamId, iat }));
  const k = typeof key === 'string' ? createPrivateKey(key) : key;
  const signature = sign('sha256', Buffer.from(`${head}.${claims}`), { key: k, dsaEncoding: 'ieee-p1363' });
  return `${head}.${claims}.${b64url(signature)}`;
}

/** Whether Apple's answer means the token will never work again, so the device should be forgotten. */
export function isDeadToken(status: number, reason: string | undefined) {
  return status === 410 || (status === 400 && (reason === 'BadDeviceToken' || reason === 'DeviceTokenNotForTopic'));
}

// ---------- provider token ----------

let jwtCache: { token: string; at: number } | null = null;
let keyObject: KeyObject | null = null;

function providerToken(): string {
  if (jwtCache && Date.now() - jwtCache.at < 50 * 60_000) return jwtCache.token;
  keyObject ??= createPrivateKey(config.push.apnsKey);
  jwtCache = { token: makeJwt(keyObject, config.push.apnsKeyId, config.push.apnsTeamId), at: Date.now() };
  return jwtCache.token;
}

// ---------- HTTP/2 to APNs ----------

const sessions = new Map<string, http2.ClientHttp2Session>();

function session(host: string) {
  const open = sessions.get(host);
  if (open && !open.closed && !open.destroyed) return open;
  const s = http2.connect(`https://${host}`);
  const drop = () => { if (sessions.get(host) === s) sessions.delete(host); };
  s.on('error', drop);
  s.on('goaway', drop);
  s.on('close', drop);
  s.unref();  // an idle connection never keeps the process alive
  sessions.set(host, s);
  return s;
}

function post(host: string, path: string, headers: Record<string, string>, body: string): Promise<{ status: number; body: string }> {
  return new Promise((resolve, reject) => {
    let req: http2.ClientHttp2Stream;
    try {
      req = session(host).request({ ':method': 'POST', ':path': path, 'content-type': 'application/json', ...headers });
    } catch (e) {
      reject(e);
      return;
    }
    let status = 0;
    let data = '';
    req.setEncoding('utf8');
    req.on('response', (h) => { status = Number(h[':status']); });
    req.on('data', (c: string) => { data += c; });
    req.on('end', () => resolve({ status, body: data }));
    req.on('error', reject);
    req.setTimeout(15_000, () => {
      req.close(http2.constants.NGHTTP2_CANCEL);
      reject(new Error('APNs did not answer in time'));
    });
    req.end(body);
  });
}

async function sendTo(device: DeviceRow, payload: object, log: Log) {
  const topic = config.push.apnsTopic || device.bundle_id;
  if (!topic) {
    await q('update push_device set last_error = $2 where token = $1', [device.token, 'No APNS_TOPIC and no bundle id from the device']);
    return;
  }
  const host = apnsHost(device.environment);
  const headers = {
    authorization: `bearer ${providerToken()}`,
    'apns-topic': topic,
    'apns-push-type': 'alert',
    'apns-priority': '10',
  };
  const body = JSON.stringify(payload);
  let res: { status: number; body: string };
  try {
    res = await post(host, `/3/device/${device.token}`, headers, body);
  } catch {
    // A stale connection: drop it and try once more on a fresh one.
    sessions.get(host)?.destroy();
    sessions.delete(host);
    res = await post(host, `/3/device/${device.token}`, headers, body);
  }
  if (res.status === 200) return;
  let reason: string | undefined;
  try {
    reason = JSON.parse(res.body)?.reason;
  } catch {
    /* no JSON body */
  }
  if (isDeadToken(res.status, reason)) {
    await q('delete from push_device where token = $1', [device.token]);
    log.info({ status: res.status, reason }, 'push: device token is no longer valid, removed');
    return;
  }
  if (res.status === 403 && reason === 'ExpiredProviderToken') jwtCache = null;
  await q('update push_device set last_error = $2 where token = $1', [device.token, `${res.status} ${reason ?? ''}`.trim()]);
  log.warn({ status: res.status, reason }, 'push: APNs refused a notification');
}

// ---------- new messages ----------

async function pushMessage(messageId: number, log: Log) {
  const devices = await q<DeviceRow>('select token, environment, bundle_id from push_device');
  if (!devices.length) return;
  const row = await q1<MessagePreview & { tid: string; from_me: boolean; muted: boolean; archived: boolean }>(
    `select ct.tid, m.body, m.from_me, coalesce(spn.name, spa.address, sh.address) as sender_name,
            c.is_group, c.title, exists(select 1 from attachment a where a.message_id = m.id) as has_attachment,
            coalesce(c.muted_until > now(), false) as muted, c.archived
     from message m join conversation c on c.id = m.conversation_id
     join conversation_thread ct on ct.conversation_id = c.id
     left join handle sh on sh.id = m.sender_handle_id
     left join person_name spn on spn.person_id = sh.person_id
     left join person_address spa on spa.person_id = sh.person_id
     where m.id = $1`,
    [messageId],
  );
  // Muted and archived chats stay quiet, as they do in every app.
  if (!row || row.from_me || row.muted || row.archived) return;
  const badge = (await q1<{ n: number }>(
    `select coalesce(sum(unread_count), 0)::int as n from conversation
     where not archived and (muted_until is null or muted_until <= now())`,
  ))?.n ?? 0;
  const payload = buildPayload(notificationText(row), row.tid, badge);
  await Promise.all(devices.map((d) => sendTo(d, payload, log).catch((e) => log.warn({ err: String(e) }, 'push: send failed'))));
}

/** Pushes every new incoming message (not history imports) while APNs is configured. */
export function startPush(log: Log) {
  if (pushEnabled()) log.info({}, 'push: Apple push notifications are on');
  bus.on('live', (ev: LiveEvent) => {
    if (ev.type !== 'message' || ev.historical || ev.fromMe || !pushEnabled()) return;
    pushMessage(ev.messageId, log).catch((e) => log.warn({ err: String(e) }, 'push: could not notify'));
  });
}

// ---------- routes (signed in only) ----------

export function registerPushRoutes(r: FastifyInstance) {
  r.post<{ Body: { token?: string; platform?: string; environment?: string; bundleId?: string } }>('/api/push/devices', async (req, reply) => {
    const token = normalizeToken(req.body?.token);
    if (!token) return reply.code(400).send({ error: 'token must be a hex device token' });
    const env = req.body?.environment;
    if (!isEnvironment(env)) return reply.code(400).send({ error: 'environment must be sandbox or production' });
    const platform = typeof req.body?.platform === 'string' && req.body.platform.trim() ? req.body.platform.trim().slice(0, 20) : 'ios';
    const bundleId = typeof req.body?.bundleId === 'string' && req.body.bundleId.trim() ? req.body.bundleId.trim().slice(0, 200) : null;
    await q(
      `insert into push_device (token, platform, environment, bundle_id) values ($1, $2, $3, $4)
       on conflict (token) do update set platform = excluded.platform, environment = excluded.environment,
         bundle_id = excluded.bundle_id, last_seen = now(), last_error = null`,
      [token, platform, env, bundleId],
    );
    return { ok: true, enabled: pushEnabled() };
  });

  r.delete<{ Params: { token: string } }>('/api/push/devices/:token', async (req) => {
    const token = normalizeToken(req.params.token);
    if (token) await q('delete from push_device where token = $1', [token]);
    return { ok: true };
  });

  r.get('/api/push/status', async () => {
    const n = (await q1<{ n: number }>('select count(*)::int as n from push_device'))?.n ?? 0;
    return { enabled: pushEnabled(), devices: n };
  });
}
