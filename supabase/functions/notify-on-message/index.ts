// Sends a push notification for a new message.
//
// Called by the messages_notify trigger (pg_net) with only the message id,
// and deployed with --no-verify-jwt because a trigger holds no user JWT.
// That is safe because the request decides nothing: public.push_targets()
// claims the message (at most once, and only while it is under two minutes
// old) and returns who to notify and what each of them may see. A forged or
// replayed call can at most send a notification that was due anyway, once.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { ACTION_TTL_SECONDS, sha256Hex, signActionToken } from '../_shared/action_token.ts';
import { apnsCategory } from './apns_category.ts';

// Who is told, and what each recipient may see, is decided in SQL
// (app_private.push_targets_for_message): their own preview setting, mutes,
// and archived chats (a recipient who archived the conversation is simply not
// returned); this only delivers it.
type Target = {
  user_id: string;
  token: string;
  platform: string;
  conversation_id: string;
  title: string;
  body: string;
  shows_itself: boolean;
  // Who sent it and which group it is in, worded by the recipient's preview
  // setting: sender is null for 'none'; chat is null for a 1:1 and for 'none'.
  sender: string | null;
  chat: string | null;
  // The recipient's unread total (muted and archived chats and muted people
  // left out), counting this message: the app-icon badge. Absent from an old
  // schema.
  badge?: number;
  // Storage path of a small picture for the notification (a photo's or video's `.t` object); null when none or when the recipient's preview setting hides content. thumb_video marks a video. Absent from an old schema.
  thumb_path?: string | null;
  thumb_video?: boolean;
  // True for an end-to-end encrypted message: the body is only a placeholder and the app must not offer Reply. Absent from an old schema.
  encrypted?: boolean;
  // Ciphertext and olm_type of an encrypted message; null unless the recipient preview is full (decided in SQL). Absent from an old schema.
  ciphertext?: string | null;
  olm_type?: number | null;
  // Public identity key and id of the sender of a pre-key message (or pre-key session key, below); a group message (olm_type 2) always has the id. Null otherwise (decided in SQL). Absent from an old schema.
  sender_key?: string | null;
  sender_id?: string | null;
  // The key of a group message's session while it waits for this phone, locked for it alone. Absent from an old schema.
  key_ciphertext?: string | null;
  key_olm_type?: number | null;
};

type ServiceAccount = { client_email: string; private_key: string };

// Google hands out an access token good for an hour. It is kept at module
// scope, so every message the same warm worker handles reuses it instead of
// signing a JWT and calling oauth2.googleapis.com first (one or two round
// trips on every push). It is refreshed five minutes before it expires, and
// at once when FCM answers 401 (see send). The token is never logged.
// ponytail: one service account per deployment, so the cache is not keyed.
const REFRESH_MARGIN_MS = 5 * 60 * 1000;
// How long the signed link to a notification picture lives; the phone fetches it on arrival.
const THUMB_TTL_SECONDS = 600;
// Whole serialized FCM message, UTF-8 bytes, above which `ct` is left out: FCM and APNs cap at 4096 B and iOS carries title/body twice.
const CT_BUDGET_BYTES = 3500;
const SENDER_KEY_RE = /^[A-Za-z0-9+/]{43}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
let cached: { token: string; expiresAt: number } | null = null;
let minting: Promise<string> | null = null;

function accessToken(serviceAccount: ServiceAccount, fresh = false): Promise<string> {
  if (!fresh && cached && cached.expiresAt - REFRESH_MARGIN_MS > Date.now()) {
    return Promise.resolve(cached.token);
  }
  // Messages handled together share one exchange.
  minting ??= mintToken(serviceAccount)
    .then(({ token, expiresIn }) => {
      cached = { token, expiresAt: Date.now() + expiresIn * 1000 };
      return token;
    })
    .finally(() => {
      minting = null;
    });
  return minting;
}

async function mintToken(
  serviceAccount: ServiceAccount,
): Promise<{ token: string; expiresIn: number }> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: 'RS256', typ: 'JWT' };
  const claim = {
    iss: serviceAccount.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  };
  const b64 = (o: unknown) =>
    btoa(JSON.stringify(o)).replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
  const unsigned = `${b64(header)}.${b64(claim)}`;

  const pem = serviceAccount.private_key
    .replace(/-----[A-Z ]+-----/g, '')
    .replace(/\s/g, '');
  const key = await crypto.subtle.importKey(
    'pkcs8',
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned)),
  );
  const jwt = `${unsigned}.${btoa(String.fromCharCode(...signature))
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')}`;

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  });
  if (!res.ok) throw new Error(`token exchange failed: ${res.status}`);
  const body = await res.json();
  const expiresIn = Number(body.expires_in);
  return { token: body.access_token, expiresIn: Number.isFinite(expiresIn) ? expiresIn : 3600 };
}

// Supabase's edge runtime keeps the worker alive for promises handed to it.
declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void };

// The caller always gets the same empty answer, straight away. The function
// needs no JWT and a member can learn a message id at once, so anything in the
// response -- counts, errors, even how long it took -- would tell a sender
// whether the other person muted them. The work runs after the answer; its
// details go to the log.
Deno.serve(async (req: Request) => {
  const payload = await req.json().catch(() => null);
  const id = payload?.record?.id;
  const rm = payload?.reaction?.message_id;
  const ru = payload?.reaction?.user_id;
  const an = payload?.admin_note?.id;
  const pn = payload?.panel_note?.id;
  // Only ids are taken from the request; everything shown comes from the
  // database. A reaction call is claimed in SQL (once per reaction change), so a forged one sends at most the push that was due.
  if (typeof rm === 'string' && typeof ru === 'string' && UUID_RE.test(rm) && UUID_RE.test(ru)) {
    EdgeRuntime.waitUntil(sendReaction(rm, ru).catch(() => console.error('reaction notify failed')));
  } else if (typeof an === 'number' && Number.isSafeInteger(an) && an > 0) {
    // Admin note: only the row id comes from the request; SQL claims it once (admin_note_targets).
    EdgeRuntime.waitUntil(sendAdminNote(an).catch(() => console.error('admin note failed')));
  } else if (typeof pn === 'number' && Number.isSafeInteger(pn) && pn > 0) {
    // Panel note: only the row id comes from the request; SQL claims it once (panel_note_targets).
    EdgeRuntime.waitUntil(sendPanelNote(pn).catch(() => console.error('panel note failed')));
  } else if (typeof id === 'string' && /^[0-9a-f-]{36}$/i.test(id)) {
    EdgeRuntime.waitUntil(send(id).catch((e) => console.error('notify failed', e)));
  }
  return new Response(null, { status: 204 });
});

async function send(id: string): Promise<void> {
  const raw = Deno.env.get('FCM_SERVICE_ACCOUNT');
  if (!raw) {
    // Loud in the log: a missing credential must not look like "nobody to
    // notify".
    console.error('FCM_SERVICE_ACCOUNT is not set');
    return;
  }
  const serviceAccount = JSON.parse(raw);

  // service_role: push_targets is revoked from every client role.
  const db = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );
  const { data, error } = await db.rpc('push_targets', { message_id: id });
  if (error) {
    console.error('push_targets failed', error.message);
    return;
  }
  const targets = (data ?? []) as Target[];
  if (!targets.length) return;
  // Who wrote the message, and which recipients chose preview 'full' (their push body is the real text). The phone saves a plain push as a message only with sender_id; a failed lookup leaves it out.
  let msgSender: string | null = null;
  let msgBody: string | null = null;
  let sentAt: string | null = null;
  let notFull = new Set<string>(targets.map((t) => t.user_id));
  try {
    const senderRow = await db.from('messages').select('sender_id, body, created_at').eq('id', id).maybeSingle();
    if (!senderRow.error && typeof senderRow.data?.created_at === 'string') {
      const parsed = Date.parse(senderRow.data.created_at);
      if (Number.isFinite(parsed)) sentAt = String(parsed);
    }
    // The push body must be the message's own text (trimmed like the SQL btrim: spaces only): a label, a cut or a placeholder body is never saved as the message.
    msgBody = !senderRow.error && typeof senderRow.data?.body === 'string' ? senderRow.data.body.replace(/^ +| +$/g, '') : null;
    msgSender = !senderRow.error && typeof senderRow.data?.sender_id === 'string' && UUID_RE.test(senderRow.data.sender_id) ? senderRow.data.sender_id : null;
    const prefRows = await db.from('notification_settings').select('user_id, preview').in('user_id', [...new Set(targets.map((t) => t.user_id))]);
    notFull = prefRows.error ? new Set<string>(targets.map((t) => t.user_id)) : new Set<string>((prefRows.data ?? []).filter((r: { preview: string }) => r.preview !== 'full').map((r: { user_id: string }) => r.user_id));
  } catch { /* leave sender_id out */ }

  // Per recipient: should this push make a sound / vibrate? Resolved in SQL (the chat's own choice, else the account's setting). A failed lookup keeps today's behaviour (sound and vibration on).
  const alerts = new Map<string, { sound: boolean; vibration: boolean }>();
  try {
    const { data: alertRows, error: alertErr } = await db.rpc('push_alerts', {
      conversation: targets[0].conversation_id,
      users: [...new Set(targets.map((t) => t.user_id))],
    });
    if (!alertErr) for (const r of (alertRows ?? []) as { user_id: string; sound: boolean; vibration: boolean }[]) alerts.set(r.user_id, { sound: r.sound, vibration: r.vibration });
  } catch { /* keep the defaults */ }

  const token = await accessToken(serviceAccount);
  const projectId = serviceAccount.project_id;
  // The buttons on the notification (Mark as read, Reply) call
  // notification-action with a token made here, per recipient and device; see
  // _shared/action_token.ts. Both keys ride in the data block, which builds
  // that do not know the buttons ignore.
  const actionKey = Deno.env.get('ACTION_TOKEN_SECRET');
  const actionUrl = `${Deno.env.get('SUPABASE_URL')!}/functions/v1/notification-action`;

  // A chat that ever held a locked message (conversations.encrypted_at, kept after deletes) never gets a reply scope, whatever this message is: decided per chat, not per message. A failed lookup counts as encrypted.
  const chatRow = await db.from('conversations').select('encrypted_at, direct_key').eq('id', targets[0].conversation_id).maybeSingle();
  const chatEncrypted = !!chatRow.error || chatRow.data?.encrypted_at != null || targets.some((t) => t.encrypted);
  // The delivered-tick push applies to chats with a direct_key (1:1 chats, and also system, admin and staff chats); a group's is null. A failed lookup counts as no direct_key (no delivered tick is better than a wrong one).
  const oneToOne = !chatRow.error && typeof chatRow.data?.direct_key === 'string';

  // A short-lived link to the small picture of a photo/video message, one per path (several recipients share it). The service role signs it; the object is private, so only the recipients push_targets chose (not muted, not archived, preview 'full') ever get the link. A missing object (an old sender never made one) or any error gives null: the push then goes out as text. The link is never logged.
  const thumbLinks = new Map<string, Promise<string | null>>();
  const thumbLink = (path: string): Promise<string | null> => {
    let p = thumbLinks.get(path);
    if (!p) {
      // Gives up after 1.5 s so a slow storage never holds the text push.
      let timer: number | undefined;
      const timeout = new Promise<null>((r) => { timer = setTimeout(() => r(null), 1500); });
      p = db.storage.from('attachments').createSignedUrl(path, THUMB_TTL_SECONDS)
        .then(({ data, error }) => (error ? null : data?.signedUrl ?? null))
        .catch(() => null);
      p = Promise.race([p, timeout]).finally(() => clearTimeout(timer));
      thumbLinks.set(path, p);
    }
    return p;
  };

  const results = await Promise.allSettled(
    targets.map(async (t) => {
      // A token that cannot be made (missing or invalid key) costs the
      // buttons only; the push itself still goes out.
      let actionData: Record<string, string> = {};
      try {
        if (!actionKey) throw new Error('ACTION_TOKEN_SECRET missing');
        actionData = {
          action_token: await signActionToken({
            u: t.user_id,
            c: t.conversation_id,
            d: await sha256Hex(t.token),
            a: chatEncrypted ? ['mark_read'] : ['mark_read', 'reply'], // an encrypted chat signs mark_read only; its Reply goes through the app's signed-in send path, never this token
            e: Math.floor(Date.now() / 1000) + ACTION_TTL_SECONDS,
          }, actionKey),
          action_url: actionUrl,
        };
      } catch (e) {
        console.error('action token not minted', (e as Error).message);
      }
      // iOS shows nothing a data-only push carries (it throttles or drops
      // them) and this app draws no push of its own there, so an iPhone
      // always gets a regular notification, grouped per chat by the system
      // (thread-id) and with the default sound. Android is untouched.
      const ios = t.platform === 'ios';
      const alert = alerts.get(t.user_id) ?? { sound: true, vibration: true };
      // The badge is a count the database computed for this recipient; a
      // missing or odd value sets nothing rather than a wrong number.
      const badge =
        typeof t.badge === 'number' && Number.isInteger(t.badge) && t.badge >= 0 ? t.badge : null;
      const thumbUrl = t.thumb_path ? await thumbLink(t.thumb_path) : null;
      // A group's alert is titled with the group and each line reads
      // "Sender: message" (WhatsApp style); a 1:1's title stays the sender.
      // An iPhone shows this block as is, and Android's app takes the same
      // pieces as data (sender, chat) for its MessagingStyle lines.
      const group = t.chat != null && t.sender != null; // != : an old schema omits the fields (undefined)
      const shown = group
        ? { title: t.chat!, body: `${t.sender}: ${t.body}` }
        : { title: t.title, body: t.body };
      const hasKey = t.olm_type === 2 && !!t.key_ciphertext && t.key_olm_type != null;
      // The link of a locked message's picture (withThumb) goes only with ct: the key that opens the picture is inside it.
      const build = (withCt: boolean, withThumb = !!thumbUrl && (withCt || !t.encrypted), withKey = withCt && hasKey) => JSON.stringify({
          message: {
            token: t.token,
            // Data only where the app shows pushes itself (0.12+), grouped
            // into one SIS notification per phone. Older builds cannot show
            // a data-only push, so they still get a regular notification.
            ...(t.shows_itself && !ios
              ? {}
              : { notification: ios ? shown : { title: t.title, body: t.body } }),
            // A push computed for one member must never be drawn by a phone
            // that has since become another member's: onBackgroundPush drops
            // a data-only push whose user_id differs from the device's
            // stored owner. Present on both send shapes, so an
            // already-drawn (notification+data) push still carries the
            // recipient for a build that later needs it.
            data: {
              user_id: t.user_id,
              // Lets the phone's receipt name the message it is about.
              message_id: id,
              ...(sentAt ? { sent_at: sentAt } : {}), // when the message was sent (millis, text); the phone shows it as the notification's time
              conversation_id: t.conversation_id,
              title: t.title,
              body: t.body,
              ...(msgSender && msgBody != null && t.body === msgBody && !t.encrypted && !notFull.has(t.user_id) ? { sender_id: msgSender } : {}), // only when the push body IS the message text
              ...(group ? { sender: t.sender!, chat: t.chat! } : {}),
              ...(t.encrypted ? { encrypted: 'true' } : {}), // FCM data values are strings
              // sk/si (pre-key sender key and id) ride only with ct, checked by shape; never logged (as ct).
              // A group message goes with its sender's id, and with its session's key (gk, gt) while the phone has not fetched that.
              ...(withCt ? { ct: t.ciphertext!, ot: String(t.olm_type) } : {}),
              ...(withCt && t.sender_id && UUID_RE.test(t.sender_id)
                ? {
                    ...((t.olm_type !== 2 || withKey) && t.sender_key && SENDER_KEY_RE.test(t.sender_key) ? { sk: t.sender_key, si: t.sender_id } : {}),
                    ...(t.olm_type === 2 ? { si: t.sender_id } : {}),
                  }
                : {}),
              ...(withKey ? { gk: t.key_ciphertext!, gt: String(t.key_olm_type) } : {}),
              ...actionData,
              ...(withThumb ? { thumb_url: thumbUrl!, thumb_kind: t.thumb_video ? 'video' : 'photo' } : {}),
              // Resolved sound / vibration for this chat ('1' / '0'); an older build ignores them.
              alert_sound: alert.sound ? '1' : '0',
              alert_vibration: alert.vibration ? '1' : '0',
              // Android has no remote badge: the app's own notification sets
              // it (Notification.setNumber) from this.
              ...(badge != null ? { badge: String(badge) } : {}),
            },
            ...(ios
              ? {
                  apns: {
                    payload: {
                      aps: {
                        'thread-id': t.conversation_id,
                        // The buttons AppDelegate.swift registers for this
                        // category; an older build has none and shows none.
                        // SIS_MESSAGE_LOCKED has only a foreground Reply (AppDelegate.swift hands the text to the app, which locks and sends it); no Mark as read.
                        category: apnsCategory(!!t.encrypted, chatEncrypted),
                        ...(alert.sound ? { sound: 'default' } : {}), // no sound field = a silent notification
                        // Runs the iPhone's notification service extension: it fetches the picture, decrypts ct into the real text, sets the one locked text of an encrypted chat, or marks a plain 1:1 message delivered (1:1 only, decided from conversations.direct_key).
                        ...(withThumb || withCt || t.encrypted || oneToOne ? { 'mutable-content': 1 } : {}),
                        ...(badge != null ? { badge } : {}),
                      },
                    },
                  },
                }
              : { android: { priority: 'high' } }),
          },
      });
      // ct rides only for a recipient the SQL gave it to (preview full), and only if the message then fits; the picture's link stays behind first: the words matter more.
      const hasCt = !!t.encrypted && !!t.ciphertext && t.olm_type != null;
      const small = (body: string) => new TextEncoder().encode(body).length <= CT_BUDGET_BYTES;
      // [picture link, session key]: without the key a new session's message would not open at all, so the link goes first.
      const parts = !hasCt ? undefined : [[true, true], [false, true], [true, false], [false, false]]
        .map(([link, key]) => [link && !!thumbUrl, key && hasKey] as const)
        .find(([link, key]) => small(build(true, link, key)));
      const fits = !!parts;
      const post = (bearer: string, ct: boolean) => fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: 'POST',
        headers: {
          authorization: `Bearer ${bearer}`,
          'content-type': 'application/json',
        },
        body: ct && parts ? build(true, ...parts) : build(false),
      });
      return post(token, fits).then(async (r) => {
        // 401: the cached token was refused (revoked, or the clock drifted).
        // Take a fresh one -- another message may already have -- and send
        // once more.
        if (r.status === 401) {
          const next = cached && cached.token !== token
            ? cached.token
            : await accessToken(serviceAccount, true);
          r = await post(next, fits);
        }
        // Too big despite the measure: send once more without the ciphertext (the phone then fetches the message). The response body is read only to match, never logged.
        if (r.status === 400 && fits && /too big|too large|exceed/i.test(await r.text().catch(() => ''))) {
          r = await post(cached?.token ?? token, false);
        }
        if (!r.ok) throw new Error(`fcm ${r.status}`);
      });
    }),
  );

  const sent = results.filter((r) => r.status === 'fulfilled').length;
  // ponytail: the message is claimed before FCM answers, so a failed send is
  // not retried; add a retry queue if lost notifications are ever reported.
  console.log(`sent ${sent} of ${targets.length}`);
}

type ReactionTarget = {
  user_id: string;
  token: string;
  platform: string;
  conversation_id: string;
  title: string;
  body: string;
  sender: string | null;
  chat: string | null;
  emoji: string | null;
  quote: string | null;
  quote_kind: string | null;
  ciphertext: string | null;
  olm_type: number | null;
  encrypted: boolean;
};

// A reaction push: who and what is decided in SQL (public.reaction_push_targets claims it once and applies the limits). The phone never gets emoji or quote of a private chat from here; it gets ct/ot and opens it itself. Logs hold counts only.
async function sendReaction(messageId: string, reactorId: string): Promise<void> {
  const raw = Deno.env.get('FCM_SERVICE_ACCOUNT');
  if (!raw) {
    console.error('FCM_SERVICE_ACCOUNT is not set');
    return;
  }
  const serviceAccount = JSON.parse(raw);
  const db = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );
  const { data, error } = await db.rpc('reaction_push_targets', { message_id: messageId, reactor: reactorId });
  if (error) {
    console.error('reaction_push_targets failed', error.message);
    return;
  }
  const targets = (data ?? []) as ReactionTarget[];
  if (!targets.length) return;

  const token = await accessToken(serviceAccount);
  const projectId = serviceAccount.project_id;
  const collapse = (await sha256Hex(messageId + ':' + reactorId)).slice(0, 32);

  const results = await Promise.allSettled(
    targets.map(async (t) => {
      const ios = t.platform === 'ios';
      const group = t.chat != null && t.sender != null;
      const shown = group
        ? { title: t.chat!, body: `${t.sender}: ${t.body}` }
        : { title: t.title, body: t.body };
      const build = (withCt: boolean) => JSON.stringify({
        message: {
          token: t.token,
          ...(ios ? { notification: shown } : {}),
          data: {
            user_id: t.user_id,
            conversation_id: t.conversation_id,
            message_id: messageId,
            kind: 'reaction',
            reactor_id: reactorId,
            title: t.title,
            body: t.body,
            ...(group ? { sender: t.sender!, chat: t.chat! } : {}),
            ...(t.emoji ? { e: t.emoji } : {}),
            ...(t.quote ? { q: t.quote } : {}),
            ...(t.quote_kind ? { qk: t.quote_kind } : {}),
            ...(t.encrypted ? { encrypted: 'true' } : {}),
            ...(withCt && t.ciphertext && t.olm_type != null
              ? { ct: t.ciphertext, ot: String(t.olm_type) }
              : {}),
          },
          ...(ios
            ? {
                apns: {
                  headers: { 'apns-collapse-id': collapse },
                  payload: { aps: { 'thread-id': t.conversation_id, sound: 'default', 'mutable-content': 1 } },
                },
              }
            : { android: { priority: 'high', collapse_key: collapse } }),
        },
      });
      const fits = !!t.ciphertext && t.olm_type != null
        && new TextEncoder().encode(build(true)).length <= CT_BUDGET_BYTES;
      const post = (bearer: string) => fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: 'POST',
        headers: { authorization: `Bearer ${bearer}`, 'content-type': 'application/json' },
        body: build(fits),
      });
      let r = await post(token);
      if (r.status === 401) {
        const next = cached && cached.token !== token
          ? cached.token
          : await accessToken(serviceAccount, true);
        r = await post(next);
      }
      if (!r.ok) throw new Error(`fcm ${r.status}`);
    }),
  );
  const sent = results.filter((r) => r.status === 'fulfilled').length;
  console.log(`reaction sent ${sent} of ${targets.length}`);
}

// Panel for another person: fixed words only, no name, count or content. Change them here only.
const PANEL_NOTE_TITLE = 'SIS';
const PANEL_NOTE_BODY = { en: 'Something new is waiting for you', tr: 'Sizi bekleyen yeni bir şey var' };

type PanelNoteTarget = {
  user_id: string;
  token: string;
  platform: string;
  lang: 'en' | 'tr';
  ttl_seconds: number;
};

async function sendPanelNote(noteId: number): Promise<void> {
  const raw = Deno.env.get('FCM_SERVICE_ACCOUNT');
  if (!raw) {
    console.error('FCM_SERVICE_ACCOUNT is not set');
    return;
  }
  const serviceAccount = JSON.parse(raw);
  const db = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );
  const { data, error } = await db.rpc('panel_note_targets', { p_note_id: noteId });
  if (error) {
    console.error('panel_note_targets failed', error.code);
    return;
  }
  const targets = (data ?? []) as PanelNoteTarget[];
  if (!targets.length) return;

  const token = await accessToken(serviceAccount);
  const projectId = serviceAccount.project_id;

  const results = await Promise.allSettled(
    targets.map(async (t) => {
      const body = JSON.stringify({
        message: {
          token: t.token,
          notification: { title: PANEL_NOTE_TITLE, body: PANEL_NOTE_BODY[t.lang] },
          data: { kind: 'panel', user_id: t.user_id },
          ...(t.platform === 'ios'
            ? {
                apns: {
                  headers: {
                    'apns-collapse-id': 'sis-panel',
                    'apns-expiration': String(Math.floor(Date.now() / 1000) + t.ttl_seconds),
                  },
                  payload: { aps: { sound: 'default' } },
                },
              }
            : {
                android: {
                  priority: 'high',
                  collapse_key: 'sis-panel',
                  ttl: `${t.ttl_seconds}s`,
                  notification: { tag: 'sis-panel' },
                },
              }),
        },
      });
      const post = (bearer: string) => fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: 'POST',
        headers: { authorization: `Bearer ${bearer}`, 'content-type': 'application/json' },
        body,
      });
      let r = await post(token);
      if (r.status === 401) {
        const next = cached && cached.token !== token
          ? cached.token
          : await accessToken(serviceAccount, true);
        r = await post(next);
      }
      if (!r.ok) throw new Error(`fcm ${r.status}`);
    }),
  );
  const sent = results.filter((r) => r.status === 'fulfilled').length;
  console.log(`panel note sent ${sent} of ${targets.length}`);
}

// Wording comes from copy-lead. Change it here only.
const ADMIN_NOTE_IOS_TITLE = 'SIS';
const ADMIN_NOTE_IOS_BODY = 'New message';

type AdminNoteTarget = {
  user_id: string;
  token: string;
  platform: string;
  epoch: number;
  n: number;
  ct: string;
  ttl_seconds: number;
};

async function sendAdminNote(noteId: number): Promise<void> {
  const raw = Deno.env.get('FCM_SERVICE_ACCOUNT');
  if (!raw) {
    console.error('FCM_SERVICE_ACCOUNT is not set');
    return;
  }
  const serviceAccount = JSON.parse(raw);
  const db = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );
  const { data, error } = await db.rpc('admin_note_targets', { p_note_id: noteId });
  if (error) {
    console.error('admin_note_targets failed', error.code);
    return;
  }
  const targets = (data ?? []) as AdminNoteTarget[];
  if (!targets.length) return;

  const token = await accessToken(serviceAccount);
  const projectId = serviceAccount.project_id;

  const results = await Promise.allSettled(
    targets.map(async (t) => {
      const ios = t.platform === 'ios';
      const build = (withCt: boolean) => JSON.stringify({
        message: {
          token: t.token,
          ...(ios
            ? { notification: { title: ADMIN_NOTE_IOS_TITLE, body: ADMIN_NOTE_IOS_BODY } }
            : {}),
          data: ios
            ? { kind: 'admin', user_id: t.user_id }
            : {
                kind: 'admin',
                user_id: t.user_id,
                e: String(t.epoch),
                n: String(t.n),
                ...(withCt ? { ct: t.ct } : {}),
              },
          ...(ios
            ? {
                apns: {
                  headers: {
                    'apns-collapse-id': 'sis-admin',
                    'apns-expiration': String(Math.floor(Date.now() / 1000) + t.ttl_seconds),
                  },
                  payload: { aps: { sound: 'default' } },
                },
              }
            : { android: { priority: 'high', collapse_key: 'sis-admin', ttl: `${t.ttl_seconds}s` } }),
        },
      });
      const fits = !ios && new TextEncoder().encode(build(true)).length <= CT_BUDGET_BYTES;
      const post = (bearer: string) => fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: 'POST',
        headers: { authorization: `Bearer ${bearer}`, 'content-type': 'application/json' },
        body: build(fits),
      });
      let r = await post(token);
      if (r.status === 401) {
        const next = cached && cached.token !== token
          ? cached.token
          : await accessToken(serviceAccount, true);
        r = await post(next);
      }
      if (!r.ok) throw new Error(`fcm ${r.status}`);
    }),
  );
  const sent = results.filter((r) => r.status === 'fulfilled').length;
  console.log(`admin note sent ${sent} of ${targets.length}`);
}
