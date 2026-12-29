import fs from 'node:fs';
import path from 'node:path';
import sharp from 'sharp';
import type { FastifyInstance } from 'fastify';
import type { WebSocket } from 'ws';
import { COOKIE, requireSession, sessionValid } from '../auth.js';
import { config } from '../config.js';
import { q, q1 } from '../db.js';
import type { BlueBubbles } from '../sources/bluebubbles.js';
import type { WhatsApp } from '../sources/whatsapp.js';
import { bus, emitLive, type LiveEvent } from '../store.js';
import { cached } from '../cache.js';
import { AVATAR_SIZES, resizedAvatar, THREAD_AVATAR_SQL, threadAvatar } from '../avatars.js';
import {
  cancelScheduled, createScheduled, editScheduled, listScheduled, ScheduleError, sendScheduledNow, toJson as scheduledJson,
} from '../scheduled.js';
import { approveSendRequest, listSendRequests, rejectSendRequest, sendText } from '../outbox.js';
import { attachmentFile } from '../attachments.js';
import {
  checkAddress, convertVoice, findContacts, react, REACTIONS, setTyping, startConversation, updatePresence,
  type ComposeService,
} from '../actions.js';
import { personTimeZone, setTimeZone, timeZoneChoices } from '../timezones.js';
import { archivedSummary, listThreads, searchMessages, threadConversations, threadMessages, type SearchFilter } from '../queries.js';

const THUMB_WIDTHS = new Set([320, 640, 1280]);
/** Image formats we make resized copies of. Others (SVG, TIFF, ...) are never decoded on the server. */
const THUMB_SOURCES = new Set(['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'image/avif', 'image/gif']);
/** Types shown in the browser. Everything else (HTML, SVG, XML, scripts, unknown) is sent as a download. */
const INLINE_TYPES = new Set([
  'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/heic', 'image/heif', 'image/avif',
  'video/mp4', 'video/quicktime', 'video/webm', 'video/3gpp',
  'audio/mpeg', 'audio/mp4', 'audio/x-m4a', 'audio/aac', 'audio/ogg', 'audio/opus', 'audio/wav', 'audio/amr', 'audio/x-caf',
  'application/pdf',
]);
// Only the image decoders we need; the rest of libvips' loaders (SVG, PDF, TIFF, ...) stay off for untrusted input.
sharp.block({ operation: ['VipsForeignLoadSvg', 'VipsForeignLoadPdf', 'VipsForeignLoadTiff', 'VipsForeignLoadMagick', 'VipsForeignLoadOpenslide', 'VipsForeignLoadFits', 'VipsForeignLoadMatrix', 'VipsForeignLoadVips', 'VipsForeignLoadPpm', 'VipsForeignLoadRad', 'VipsForeignLoadAnalyze', 'VipsForeignLoadCsv', 'VipsForeignLoadJp2k'] });
const thumbsInflight = new Map<string, Promise<string>>();

/** Returns the relative path of a resized WebP copy of an image attachment, creating it if needed. */
function thumbnail(id: number, rel: string, width: number): Promise<string> {
  const out = path.posix.join('thumbs', `${id}-${width}.webp`);
  const abs = path.join(config.attachmentsDir, out);
  if (fs.existsSync(abs)) return Promise.resolve(out);
  let p = thumbsInflight.get(out);
  if (!p) {
    p = (async () => {
      await fs.promises.mkdir(path.dirname(abs), { recursive: true });
      const tmp = `${abs}.${process.pid}.tmp`;
      await sharp(path.join(config.attachmentsDir, rel), { failOn: 'error' })
        .rotate()
        .resize({ width, withoutEnlargement: true })
        .webp({ quality: 78 })
        .toFile(tmp);
      await fs.promises.rename(tmp, abs);
      return out;
    })().finally(() => thumbsInflight.delete(out));
    thumbsInflight.set(out, p);
  }
  return p;
}

export function registerApiRoutes(app: FastifyInstance, bb: BlueBubbles, wa: WhatsApp) {
  // ---------- live updates ----------
  const sockets = new Set<WebSocket>();
  let refreshPending = false;
  const broadcast = (data: unknown) => {
    const json = JSON.stringify(data);
    for (const s of sockets) if (s.readyState === s.OPEN) s.send(json);
  };
  bus.on('live', async (ev: LiveEvent) => {
    // History imports produce thousands of inserts: coalesce them into periodic refresh hints.
    if (ev.type === 'message' && ev.historical) {
      if (!refreshPending) {
        refreshPending = true;
        setTimeout(() => { refreshPending = false; broadcast({ type: 'refresh' }); }, 3000);
      }
      return;
    }
    if (ev.type === 'message') {
      const row = await q1(
        `select ct.tid, m.body, m.service, m.from_me, coalesce(spn.name, spa.address, sh.address) as sender_name,
                c.is_group, c.title, exists(select 1 from attachment a where a.message_id = m.id) as has_attachment,
                coalesce(c.muted_until > now(), false) as muted, c.archived
         from message m join conversation c on c.id = m.conversation_id
         join conversation_thread ct on ct.conversation_id = c.id
         left join handle sh on sh.id = m.sender_handle_id
         left join person_name spn on spn.person_id = sh.person_id
         left join person_address spa on spa.person_id = sh.person_id
         where m.id = $1`,
        [ev.messageId],
      ).catch(() => undefined);
      broadcast({ ...ev, ...(row ? { tid: row.tid, preview: row } : {}) });
      return;
    }
    if (ev.type === 'typing') {
      const row = await q1<{ tid: string; network: string; name: string | null }>(
        `select ct.tid, c.network,
                (select coalesce(pn.name, h.display_name, h.address) from handle h left join person_name pn on pn.person_id = h.person_id
                 where h.network = c.network and h.address = $2) as name
         from conversation_thread ct join conversation c on c.id = ct.conversation_id where ct.conversation_id = $1`,
        [ev.conversationId, ev.sender?.address ?? null],
      ).catch(() => undefined);
      if (row) {
        broadcast({
          type: 'typing', tid: row.tid, conversationId: ev.conversationId, network: row.network, typing: ev.typing,
          audio: !!ev.audio, name: row.name, sender: ev.sender?.address ?? null,
        });
      }
      return;
    }
    broadcast(ev);
  });
  // Offline on WhatsApp unless I am typing there: settles it after a restart, and retries when WhatsApp couldn't be told.
  updatePresence(wa).catch(() => {});
  setInterval(() => updatePresence(wa).catch(() => {}), 30_000).unref();

  app.get('/api/live', { websocket: true }, async (socket, req) => {
    // WebSockets aren't covered by CORS: only this app's own pages may open the live feed.
    const origin = req.headers.origin;
    let sameOrigin = false;
    try {
      sameOrigin = !!origin && new URL(origin).host === req.host;
    } catch {
      /* malformed origin */
    }
    if (!sameOrigin) {
      socket.close(4403, 'origin not allowed');
      return;
    }
    if (!(await sessionValid(req.cookies[COOKIE]))) {
      socket.close(4401, 'not logged in');
      return;
    }
    sockets.add(socket);
    const ping = setInterval(() => socket.ping(), 30_000);
    socket.on('close', () => {
      sockets.delete(socket);
      clearInterval(ping);
    });
  });

  // Everything below needs a session.
  app.register(async (r) => {
    r.addHook('preHandler', requireSession);

    r.get('/api/status', async () => ({ bluebubbles: { ...bb.status, url: bb.currentUrl }, whatsapp: await wa.status(), timeZone: config.timeZone }));

    r.put<{ Body: { url?: string; password?: string } }>('/api/settings/bluebubbles', async (req, reply) => {
      if (!req.body?.url || !req.body?.password) return reply.code(400).send({ error: 'Address and password are required' });
      await bb.configure(req.body.url, req.body.password);
      return { ok: true };
    });

    r.post('/api/whatsapp/pair', async () => wa.pair());
    r.post('/api/whatsapp/logout', async () => wa.logout());

    // ---------- inbox ----------
    // The inbox, or with ?archived=1 the archived threads. The inbox's headers carry the Archived row's numbers.
    r.get<{ Querystring: { limit?: string; offset?: string; archived?: string } }>('/api/threads', async (req, reply) => {
      const archived = req.query.archived === '1' || req.query.archived === 'true';
      if (!archived) {
        const s = await archivedSummary();
        reply.header('x-archived-count', s.archivedCount).header('x-archived-unread', s.archivedUnread);
      }
      return listThreads({ limit: Number(req.query.limit ?? 100), offset: Number(req.query.offset ?? 0), archived, pinnedFirst: true });
    });

    r.get('/api/threads/archived-summary', async () => archivedSummary());

    r.get<{ Params: { tid: string } }>('/api/threads/:tid', async (req, reply) => {
      const detail = await cached(`thread:${req.params.tid}`, () => threadDetail(req.params.tid));
      return detail ?? reply.code(404).send({ error: 'thread not found' });
    });

    const threadDetail = async (tid: string) => {
      const convs = await threadConversations(tid);
      if (!convs.length) return null;
      const isGroup = convs[0].is_group;
      const personId = tid.startsWith('p') ? Number(tid.slice(1)) : null;
      const name = personId
        ? (await q1(`select coalesce(pn.name, pa.address) as name from (select $1::bigint as id) p
                     left join person_name pn on pn.person_id = p.id left join person_address pa on pa.person_id = p.id`, [personId]))?.name
        : null;
      const members = await q(
        `select distinct h.id, h.network, h.address, coalesce(pn.name, h.display_name) as name
         from conversation_member cm join handle h on h.id = cm.handle_id
         left join person_name pn on pn.person_id = h.person_id
         where cm.conversation_id = any($1)`,
        [convs.map((c) => c.id)],
      );
      const lastServices = await q(
        `select distinct on (conversation_id) conversation_id, service from message
         where conversation_id = any($1) order by conversation_id, sent_at desc`,
        [convs.map((c) => c.id)],
      );
      const svc = new Map(lastServices.map((r) => [r.conversation_id, r.service]));
      const avatar = (await q1<{ v: string | null }>(`select ${THREAD_AVATAR_SQL('$1::bigint', '$2::bigint')} as v`, [personId, convs[0].id]))?.v ?? null;
      return {
        tid: tid,
        isGroup,
        avatar,
        archived: convs.every((c) => c.archived),
        pinned: convs.some((c) => !!c.pinned_at),
        muted: convs.every((c) => !!c.muted_until && new Date(c.muted_until) > new Date()),
        /** Where the person lives (IANA name), or null when it isn't set. Always null for groups. */
        timeZone: personId ? await personTimeZone(personId) : null,
        title: convs[0].title ?? name ?? members.map((m) => m.name ?? m.address).join(', '),
        conversations: convs.map((c) => ({
          id: c.id, network: c.network, title: c.title, lastMessageAt: c.last_message_at, unread: c.unread_count,
          lastService: svc.get(c.id) ?? (c.network === 'whatsapp' ? 'whatsapp' : 'imessage'),
        })),
        members,
      };
    };

    r.get<{ Params: { tid: string }; Querystring: { before?: string; after?: string; around?: string; limit?: string } }>(
      '/api/threads/:tid/messages',
      async (req, reply) => {
        const convs = await threadConversations(req.params.tid);
        if (!convs.length) return reply.code(404).send({ error: 'thread not found' });
        const { before, after, around, limit } = req.query;
        return threadMessages(convs.map((c) => c.id), {
          before, after, around: around ? Number(around) : undefined, limit: limit ? Number(limit) : undefined,
        });
      },
    );

    // Mute or unmute every chat in a thread. WhatsApp chats are muted on the WhatsApp account too (so the phone
    // matches); iMessage has no shared mute setting the Mac can change, so those are muted in Message Hub only.
    r.post<{ Params: { tid: string }; Body: { muted?: boolean; hours?: number | null } }>('/api/threads/:tid/mute', async (req, reply) => {
      const convs = await threadConversations(req.params.tid);
      if (!convs.length) return reply.code(404).send({ error: 'thread not found' });
      const muted = !!req.body?.muted;
      const hours = Number(req.body?.hours);
      const until = muted && Number.isFinite(hours) && hours > 0 ? new Date(Date.now() + hours * 3_600_000) : null;
      for (const c of convs) {
        if (c.network === 'whatsapp') {
          await wa.setMute(c.source_id, muted, until).catch((e) => {
            throw Object.assign(new Error(`Couldn't change the mute setting on WhatsApp: ${e instanceof Error ? e.message : e}`), { statusCode: 502 });
          });
        }
        await q('update conversation set muted_until = $2 where id = $1', [c.id, muted ? (until ?? 'infinity') : null]);
        emitLive({ type: 'conversation-updated', conversationId: c.id });
      }
      return { ok: true, muted, until };
    });

    // Pin or unpin a thread: pinned threads stay at the top of the list, in the order they were pinned. Pins live only
    // in the hub, so nothing is sent to iMessage or WhatsApp and the phone's own pins are left alone.
    for (const [action, pinned] of [['pin', true], ['unpin', false]] as const) {
      r.post<{ Params: { tid: string } }>(`/api/threads/:tid/${action}`, async (req, reply) => {
        const convs = await threadConversations(req.params.tid);
        if (!convs.length) return reply.code(404).send({ error: 'thread not found' });
        // Pinning again keeps the original pin time (and so the thread's place among the pins).
        const ids = convs.map((c) => c.id);
        const row = await q1<{ at: string | null }>(
          pinned
            ? `with t as (select coalesce(min(pinned_at), now()) as at from conversation where id = any($1))
               update conversation c set pinned_at = t.at from t where c.id = any($1) returning t.at`
            : 'update conversation set pinned_at = null where id = any($1) returning null::timestamptz as at',
          [ids],
        );
        const at = row?.at ?? null;
        for (const id of ids) emitLive({ type: 'conversation-updated', conversationId: id });
        return { ok: true, pinned, pinnedAt: at };
      });
    }

    // The time zone of the person a thread is with, so the apps can show what time it is for them. Kept on the person,
    // so it is the same for their iMessage and WhatsApp chats. Private to the hub. null clears it.
    r.post<{ Params: { tid: string }; Body: { timeZone?: string | null } }>('/api/threads/:tid/time-zone', async (req) => ({
      ok: true, timeZone: await setTimeZone(req.params.tid, req.body?.timeZone),
    }));
    r.get('/api/time-zones', async () => timeZoneChoices());

    // Archive or unarchive every chat in a thread (a person's 1:1 chats are one thread). A thread counts as archived
    // when all its chats are; new messages never un-archive it. WhatsApp chats are archived on the account too, so the
    // phone matches; iMessage has no archive the Mac can read or change, so those are archived in Message Hub only.
    for (const [action, archived] of [['archive', true], ['unarchive', false]] as const) {
      r.post<{ Params: { tid: string } }>(`/api/threads/:tid/${action}`, async (req, reply) => {
        const convs = await threadConversations(req.params.tid);
        if (!convs.length) return reply.code(404).send({ error: 'thread not found' });
        for (const c of convs) {
          if (c.network === 'whatsapp') {
            await wa.setArchive(c.id, c.source_id, archived).catch((e) => {
              throw Object.assign(new Error(`Couldn't change the archive setting on WhatsApp: ${e instanceof Error ? e.message : e}`), { statusCode: 502 });
            });
          }
          // An archived chat leaves the pins, as in WhatsApp.
          await q(`update conversation set archived = $2, pinned_at = case when $2 then null else pinned_at end where id = $1`, [c.id, archived]);
          emitLive({ type: 'conversation-updated', conversationId: c.id });
        }
        return { ok: true, archived };
      });
    }

    r.post<{ Params: { tid: string } }>('/api/threads/:tid/read', async (req) => {
      const convs = await threadConversations(req.params.tid);
      for (const c of convs) {
        if (c.unread_count > 0 || c.network === 'whatsapp') {
          if (c.network === 'apple') await bb.markRead(c.source_id).catch(() => {});
          else await wa.markRead(c.id, c.source_id).catch(() => {});
        }
        if (c.unread_count > 0) {
          await q('update conversation set unread_count = 0 where id = $1', [c.id]);
          emitLive({ type: 'conversation-updated', conversationId: c.id });
        }
      }
      return { ok: true };
    });

    // Mark a thread unread as a reminder. Only in the hub: the phone and WhatsApp keep it as read, and opening it clears it.
    r.post<{ Params: { tid: string } }>('/api/threads/:tid/unread', async (req, reply) => {
      const convs = await threadConversations(req.params.tid);
      if (!convs.length) return reply.code(404).send({ error: 'thread not found' });
      if (convs.every((c) => c.unread_count === 0)) {
        await q('update conversation set unread_count = 1 where id = $1 and unread_count = 0', [convs[0].id]);
        emitLive({ type: 'conversation-updated', conversationId: convs[0].id });
      }
      return { ok: true };
    });

    const pickConversation = async (tid: string, conversationId?: number) => {
      const convs = await threadConversations(tid);
      const conv = conversationId ? convs.find((c) => c.id === Number(conversationId)) : convs[0];
      if (!conv) throw Object.assign(new Error('conversation not found'), { statusCode: 404 });
      return conv;
    };

    r.post<{ Params: { tid: string }; Body: { text?: string; conversationId?: number; replyToId?: number } }>(
      '/api/threads/:tid/send',
      async (req, reply) => {
        const text = req.body?.text?.trim();
        if (!text) return reply.code(400).send({ error: 'text is required' });
        const conv = await pickConversation(req.params.tid, req.body.conversationId);
        await sendText(bb, wa, conv, text, req.body.replyToId);
        return { ok: true };
      },
    );

    // ---------- scheduled messages: sent by the hub (scheduled.ts) at the chosen time ----------
    // Not available to MCP: Claude's sends always go through the approval queue.
    const scheduledId = (s: string) => {
      const id = Number(s);
      if (!Number.isSafeInteger(id)) throw new ScheduleError(404, 'Scheduled message not found.');
      return id;
    };
    r.post<{ Params: { tid: string }; Body: { text?: string; sendAt?: string; conversationId?: number; replyTo?: number } }>(
      '/api/threads/:tid/scheduled',
      async (req, reply) => {
        const b = req.body ?? {};
        const row = await createScheduled({ tid: req.params.tid, text: b.text, sendAt: b.sendAt, conversationId: b.conversationId, replyTo: b.replyTo });
        return reply.code(201).send(scheduledJson(row));
      },
    );
    r.get<{ Params: { tid: string } }>('/api/threads/:tid/scheduled', async (req) => (await listScheduled(req.params.tid)).map(scheduledJson));
    r.get('/api/scheduled', async () => (await listScheduled()).map(scheduledJson));
    r.patch<{ Params: { id: string }; Body: { text?: string; sendAt?: string } }>('/api/scheduled/:id', async (req) =>
      scheduledJson(await editScheduled(scheduledId(req.params.id), { text: req.body?.text, sendAt: req.body?.sendAt })));
    r.delete<{ Params: { id: string } }>('/api/scheduled/:id', async (req) => scheduledJson(await cancelScheduled(scheduledId(req.params.id))));
    // Also the retry for a failed one.
    r.post<{ Params: { id: string } }>('/api/scheduled/:id/send-now', async (req) =>
      scheduledJson(await sendScheduledNow(bb, wa, scheduledId(req.params.id))));

    // ---------- reactions, typing ----------
    r.get('/api/reactions', async () => REACTIONS);

    r.post<{ Params: { id: string }; Body: { emoji?: string | null } }>('/api/messages/:id/react', async (req) => {
      await react(bb, wa, Number(req.params.id), req.body?.emoji || null);
      return { ok: true };
    });

    r.post<{ Params: { tid: string }; Body: { conversationId?: number; typing?: boolean; audio?: boolean } }>(
      '/api/threads/:tid/typing',
      async (req) => {
        const conv = await pickConversation(req.params.tid, req.body?.conversationId);
        // Typing is best effort: a failure here should never show up as an error in the composer.
        await setTyping(bb, wa, conv, !!req.body?.typing, !!req.body?.audio).catch((e) => req.log.warn({ err: String(e) }, 'typing failed'));
        return { ok: true };
      },
    );

    // ---------- new conversations ----------
    r.get<{ Querystring: { q?: string } }>('/api/contacts', async (req) => findContacts(String(req.query.q ?? '').slice(0, 100)));

    r.get<{ Querystring: { address?: string } }>('/api/compose/check', async (req) => checkAddress(bb, wa, String(req.query.address ?? '').slice(0, 200)));

    r.post<{ Body: { addresses?: string[]; service?: ComposeService; text?: string } }>('/api/compose', async (req, reply) => {
      const { addresses, service, text } = req.body ?? {};
      if (!Array.isArray(addresses) || !['imessage', 'sms', 'whatsapp'].includes(String(service))) {
        return reply.code(400).send({ error: 'addresses and service are required' });
      }
      const tid = await startConversation(bb, wa, addresses.map(String), service!, String(text ?? ''));
      return { ok: true, tid };
    });

    // ---------- messages Claude asked to send: only a signed-in user can approve them ----------
    r.get<{ Querystring: { status?: string } }>('/api/send-requests', async (req) => listSendRequests(req.query.status || undefined));
    r.post<{ Params: { id: string } }>('/api/send-requests/:id/approve', async (req) => approveSendRequest(bb, wa, Number(req.params.id)));
    r.post<{ Params: { id: string } }>('/api/send-requests/:id/reject', async (req) => rejectSendRequest(Number(req.params.id)));

    r.post<{ Params: { tid: string } }>('/api/threads/:tid/send-file', async (req, reply) => {
      const part = await req.file({ limits: { fileSize: 100 * 1024 * 1024 } });
      if (!part) return reply.code(400).send({ error: 'file is required' });
      const buffer = await part.toBuffer();
      const fields = part.fields as Record<string, { value?: string } | undefined>;
      const conversationId = fields.conversationId?.value ? Number(fields.conversationId.value) : undefined;
      const caption = fields.caption?.value?.trim() || undefined;
      // A voice message recorded in the browser: converted to each service's voice note format first.
      const voice = fields.voice?.value === 'true';
      const conv = await pickConversation(req.params.tid, conversationId);
      let file = { buffer, filename: part.filename || 'file', mime: part.mimetype || 'application/octet-stream' };
      let seconds = 0;
      if (voice) {
        const converted = await convertVoice(buffer, conv.network);
        file = converted;
        seconds = converted.seconds;
      }
      try {
        if (conv.network === 'apple') {
          await bb.sendFile(conv.source_id, file, { voice });
          if (caption) await bb.sendText(conv.source_id, caption);
        } else {
          await wa.sendFile(conv.source_id, file, caption, voice ? { seconds } : undefined);
        }
      } catch (e: any) {
        throw Object.assign(new Error(e?.statusCode ? e.message : `Not sent: ${e?.message ?? e}`), { statusCode: e?.statusCode ?? 502 });
      }
      return { ok: true };
    });

    // ---------- search ----------
    r.get<{ Querystring: { q?: string; tid?: string; service?: string; limit?: string; offset?: string } }>('/api/search', async (req) => {
      const { q: text = '', tid, service, limit, offset } = req.query;
      return searchMessages({
        text, tid: tid || undefined, service: (service || undefined) as SearchFilter['service'],
        limit: Number(limit ?? 50), offset: Number(offset ?? 0),
      });
    });

    // ---------- profile photos ----------
    // /api/avatars/p12?w=64&v=<version>: the photo shown for a person or group thread (see avatars.ts for which one wins).
    // The version in the thread list changes when the photo does, so a versioned URL can be cached forever.
    r.get<{ Params: { tid: string }; Querystring: { w?: string; v?: string } }>('/api/avatars/:tid', async (req, reply) => {
      const av = await threadAvatar(req.params.tid);
      if (!av) return reply.code(404).send({ error: 'no photo' });
      const width = AVATAR_SIZES.has(Number(req.query.w)) ? Number(req.query.w) : 256;
      const etag = `"${av.etag}-${width}"`;
      reply.header('etag', etag);
      reply.header('x-content-type-options', 'nosniff');
      reply.header('cache-control', req.query.v === av.etag ? 'private, max-age=31536000, immutable' : 'private, max-age=0, must-revalidate');
      if (req.headers['if-none-match'] === etag) return reply.code(304).send();
      return reply.type('image/webp').send(await resizedAvatar(av.etag, av.data, width));
    });

    // ---------- attachments ----------
    const failed = new Map<number, { at: number; error: string }>();
    r.get<{ Params: { id: string }; Querystring: { w?: string; retry?: string } }>('/api/attachments/:id', async (req, reply) => {
      const id = Number(req.params.id);
      const a = await q1<{ storage_path: string | null; mime: string | null; filename: string | null; network: string }>(
        `select a.storage_path, a.mime, a.filename, c.network from attachment a
         join message m on m.id = a.message_id join conversation c on c.id = m.conversation_id where a.id = $1`,
        [id],
      );
      if (!a) return reply.code(404).send({ error: 'not found' });
      let rel = a.storage_path;
      if (!rel || !fs.existsSync(path.join(config.attachmentsDir, rel))) {
        // A photo iCloud couldn't deliver is not retried on every scroll; "Try again" in the app waits this out.
        const failedAt = failed.get(id);
        if (failedAt && Date.now() - failedAt.at < 10 * 60_000 && !req.query.retry) {
          return reply.code(502).send({ error: failedAt.error });
        }
        try {
          rel = await attachmentFile(bb, wa, id);
        } catch (e) {
          const error = e instanceof Error ? e.message : String(e);
          failed.set(id, { at: Date.now(), error });
          return reply.code(502).send({ error });
        }
        failed.delete(id);
      }
      const updated = await q1<{ mime: string | null }>('select mime from attachment where id = $1', [id]);
      reply.header('cache-control', 'private, max-age=31536000, immutable');
      // Attachments come from other people. Even when opened directly in a tab they must not run as part of this
      // app: no scripts, no plugins, and anything outside a short list of media types is a download, never a page.
      reply.header('content-security-policy', "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'; sandbox");
      reply.header('x-content-type-options', 'nosniff');
      const mime = (updated?.mime ?? '').toLowerCase().split(';')[0].trim();
      const inline = INLINE_TYPES.has(mime);
      reply.header('content-disposition', `${inline ? 'inline' : 'attachment'}; filename="${(a.filename ?? `attachment-${id}`).replace(/[^\w.\- ]/g, '_')}"`);
      // ?w=640 etc.: a resized WebP for message bubbles, made once and kept next to the original.
      const width = Number(req.query.w);
      if (THUMB_WIDTHS.has(width) && THUMB_SOURCES.has(mime)) {
        const thumb = await thumbnail(id, rel, width).catch((e) => {
          req.log.warn({ attachmentId: id, err: String(e) }, 'thumbnail failed, sending the original');
          return null;
        });
        if (thumb) return reply.type('image/webp').header('content-disposition', 'inline').sendFile(thumb, config.attachmentsDir);
      }
      reply.type(inline ? mime : 'application/octet-stream');
      return reply.sendFile(rel, config.attachmentsDir);
    });
  });
}
