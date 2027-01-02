// notify-on-message against the real local database, with FCM stood in for.
//
// The seam under test: what push_targets() says about each recipient ->
// what the function sends to FCM. From 0.12 a device that shows pushes
// itself (device_tokens.shows_itself) must get DATA ONLY -- a notification
// block would make Android draw its own notification beside the app's
// grouped one. Every other device is an older build that cannot draw a
// data-only push, so it must still get the notification block, or it goes
// silent. Both kinds sit on the same delivery list, so both are asserted
// from ONE message: a function that treats everyone alike fails one side.
//
// The function is loaded as deployed (Deno.serve + EdgeRuntime.waitUntil);
// only Google's two endpoints are replaced. Everything else -- the RPC, the
// claim, the per-recipient wording -- is the local stack.
//
// Run (the local stack must be up, `supabase status -o env` gives the key):
//   docker run --rm --add-host host.docker.internal:host-gateway \
//     -v "$PWD":/w -w /w -e SUPABASE_TEST_SERVICE_KEY="<SECRET_KEY>" \
//     denoland/deno:2.9.7 test --no-check --no-lock --allow-all \
//     test/edge/notify_on_message_test.ts
import postgres from 'npm:postgres@3.4.5';
import { assert, assertEquals } from 'jsr:@std/assert@1';
import { ACTION_TTL_SECONDS, sha256Hex, verifyActionToken } from '../../supabase/functions/_shared/action_token.ts';

const apiUrl = Deno.env.get('SUPABASE_TEST_URL') ?? 'http://host.docker.internal:54321';
const dbUrl = Deno.env.get('SUPABASE_TEST_DB_URL') ??
  'postgresql://postgres:postgres@host.docker.internal:54322/postgres';
const serviceKey = Deno.env.get('SUPABASE_TEST_SERVICE_KEY') ?? '';
if (!serviceKey) throw new Error('SUPABASE_TEST_SERVICE_KEY is not set (the stack\'s SECRET_KEY)');

// A throwaway service account: the function signs its OAuth assertion with
// this key; the stand-in token endpoint accepts anything.
const pair = await crypto.subtle.generateKey(
  {
    name: 'RSASSA-PKCS1-v1_5',
    modulusLength: 2048,
    publicExponent: new Uint8Array([1, 0, 1]),
    hash: 'SHA-256',
  },
  true,
  ['sign', 'verify'],
);
const der = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
const pem = `-----BEGIN PRIVATE KEY-----\n${
  btoa(String.fromCharCode(...der)).match(/.{1,64}/g)!.join('\n')
}\n-----END PRIVATE KEY-----\n`;
Deno.env.set('FCM_SERVICE_ACCOUNT', JSON.stringify({
  client_email: 'sender@sis-test.iam.gserviceaccount.com',
  private_key: pem,
  project_id: 'sis-test',
}));
Deno.env.set('SUPABASE_URL', apiUrl);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', serviceKey);
const actionSecret = 'qa-act-edge-01';
Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);

// Google stood in for; everything else goes to the real stack.
type Sent = { url: string; message: Record<string, unknown> };
const sent: Sent[] = [];
const realFetch = globalThis.fetch;
// When set, the delivery list comes back as a database without the 0.30.6
// and 0.30.8 columns returns it: no sender, no chat, no badge (a function
// deployed ahead of its migration, or rolled back behind it).
let oldSchema = false;
// When set, the push_alerts lookup (per-chat sound/vibration) answers HTTP 500, as a database without the function, or one that is down, would.
let alertsFail = false;
// When set, reading the message row itself answers HTTP 500.
let messageFail = false;
// 0.30.12: what Google's token endpoint and FCM saw, and how they answer.
let mints = 0; // access tokens minted
let mintGate: Promise<void> | null = null; // holds the token endpoint's answer
let mintExtra: Record<string, unknown> = { expires_in: 3600 };
const tokenPrefix = 'ya29.edge-secret-';
let fcmRefusals = 0; // the next N FCM sends are refused with 401
const fcmAttempts: string[] = []; // the Authorization header of every FCM send
globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  if (oldSchema && url.includes('/rest/v1/rpc/push_targets')) {
    const res = await realFetch(input, init);
    const rows = (await res.json()) as Record<string, unknown>[];
    return Response.json(rows.map(({ sender: _s, chat: _c, badge: _b, ...rest }) => rest), { status: res.status });
  }
  if (messageFail && url.includes('/rest/v1/messages')) {
    return Response.json({ message: 'edge test: messages is down' }, { status: 500 });
  }
  if (alertsFail && url.includes('/rest/v1/rpc/push_alerts')) {
    return Response.json({ message: 'edge test: push_alerts is down' }, { status: 500 });
  }
  if (url.startsWith('https://oauth2.googleapis.com/')) {
    mints++;
    const n = mints;
    if (mintGate) await mintGate;
    return Response.json({ access_token: `${tokenPrefix}${n}`, token_type: 'Bearer', ...mintExtra });
  }
  if (url.startsWith('https://fcm.googleapis.com/')) {
    const auth = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined)).get('authorization') ?? '';
    fcmAttempts.push(auth);
    if (fcmRefusals > 0) {
      fcmRefusals--;
      return Response.json({ error: { code: 401, status: 'UNAUTHENTICATED' } }, { status: 401 });
    }
    const body = JSON.parse(String(init?.body ?? (input as Request).body));
    sent.push({ url, message: Deno.env.get('ACTION_TOKEN_SECRET') ? await checkActions(body.message) : body.message });
    return Response.json({ name: `projects/sis-test/messages/${sent.length}` });
  }
  return realFetch(input, init);
};

// Update 1 slice 11b: every push carries the notification buttons' ticket --
// action_token (signed for exactly this recipient, chat and device) and
// action_url -- and an iPhone alert names the SIS_MESSAGE category. Checked
// here on every send, then removed, so the shapes below stay the pre-11b
// ones: the old keys must be unchanged.
const actionUrl = `${apiUrl}/functions/v1/notification-action`;
async function checkActions(message: Record<string, unknown>) {
  const m = structuredClone(message);
  const data = m.data as Record<string, unknown>;
  const raw = JSON.stringify(message);
  assertEquals(data.action_url, actionUrl, `action_url: ${raw}`);
  // A picture link always travels with an action_url on the same host: the
  // phone fetches a picture only from the host it already talks to.
  if ('thumb_url' in data) {
    assertEquals(new URL(String(data.thumb_url)).host.toLowerCase(), new URL(String(data.action_url)).host.toLowerCase(),
      `thumb_url and action_url on one host: ${raw}`);
  }
  const claims = await verifyActionToken(String(data.action_token), actionSecret);
  assert(claims, `action_token does not verify: ${raw}`);
  assertEquals(await verifyActionToken(String(data.action_token), serviceKey), null, `the service-role key no longer signs tokens: ${raw}`);
  const now = Math.floor(Date.now() / 1000);
  // 4b Group J: decided per chat, from the database: a chat that ever held a
  // locked message (conversations.encrypted_at) signs mark_read only, whatever
  // this message is; a plain chat signs both.
  const [chat] = await sql`select encrypted_at from public.conversations where id = ${String(data.conversation_id)}`;
  assert(chat, `the chat exists: ${raw}`);
  assertEquals({ ...claims, e: 0 }, {
    u: data.user_id,
    c: data.conversation_id,
    d: await sha256Hex(String(m.token)),
    a: chat.encrypted_at === null ? ['mark_read', 'reply'] : ['mark_read'],
    e: 0,
  }, `the token names this recipient, chat and device: ${raw}`);
  assert(Math.abs(claims.e - (now + ACTION_TTL_SECONDS)) <= 60, `expires in an hour: ${claims.e}`);
  delete data.action_token;
  delete data.action_url;
  const aps = (m.apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps;
  if (aps) {
    // Step 4a: an encrypted message names the locked category (no inline
    // Reply); it stays on the message so the encrypted test can see it.
    if (data.encrypted === 'true') {
      assertEquals(aps.category, 'SIS_MESSAGE_LOCKED', `an encrypted iPhone alert names the locked category: ${raw}`);
    } else {
      assertEquals(aps.category, 'SIS_MESSAGE', `an iPhone alert names the category: ${raw}`);
      delete aps.category;
    }
  }
  return m;
}

// The runtime the function is deployed into.
let handler: ((req: Request) => Response | Promise<Response>) | undefined;
const pending: Promise<unknown>[] = [];
(globalThis as Record<string, unknown>).EdgeRuntime = {
  waitUntil: (p: Promise<unknown>) => pending.push(p),
};
Object.defineProperty(Deno, 'serve', {
  configurable: true,
  writable: true,
  value: (h: typeof handler) => {
    handler = h;
    return { finished: Promise.resolve(), shutdown: () => Promise.resolve() };
  },
});
await import('../../supabase/functions/notify-on-message/index.ts');

const sql = postgres(dbUrl, { max: 1, onnotice: () => {} });

/** 0.30.8: [uid]'s own unread total, straight from the database -- the badge their push must carry. */
async function unreadOf(uid: string): Promise<number> {
  const [{ n }] = await sql`select app_private.unread_total(${uid}::uuid)::int as n`;
  return n as number;
}

/** The send time a push of message [id] must carry: created_at in whole milliseconds, as text. */
async function sentAtOf(id: string): Promise<string> {
  const [{ ms }] = await sql`select floor(extract(epoch from created_at) * 1000)::bigint::text as ms from public.messages where id = ${id}::uuid`;
  return ms as string;
}

/** Runs [body] as [uid] on [session], the way a signed-in client reaches SQL. */
function as<T>(uid: string, email: string, session: string, body: (tx: postgres.TransactionSql) => Promise<T>) {
  return sql.begin(async (tx) => {
    await tx`select set_config('request.jwt.claims', ${JSON.stringify({
      sub: uid,
      role: 'authenticated',
      email,
      session_id: session,
    })}, true)`;
    await tx`set local role authenticated`;
    return await body(tx);
  });
}

Deno.test({
  name: 'one message: data only to the phone that shows pushes itself, a notification to the older build, each addressed to its recipient',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const people = ['sender', 'newbuild', 'oldbuild'].map((who, i) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `${who}-${run}@edge.test`,
      name: `${who[0].toUpperCase()}${who.slice(1)}`,
      token: `edge-${who}-${run}`.padEnd(16, '0'),
      i,
    }));
    const [sender, newBuild, oldBuild] = people;
    const title = `edge-group-${run}`;
    try {
      for (const p of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${p.id}, ${p.email}, now(), ${sql.json({ full_name: p.name })})`;
        await sql`insert into app_private.allowlist(email) values (${p.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${p.session}, ${p.id}, now(), now())`;
        await as(p.id, p.email, p.session, (tx) => tx`select public.activate_session()`);
      }
      // 0.12: registers saying it shows pushes itself.
      await as(newBuild.id, newBuild.email, newBuild.session,
        (tx) => tx`select public.register_device_token(${newBuild.token}, 'android', true)`);
      // 0.11: the two-argument call it has always made.
      await as(oldBuild.id, oldBuild.email, oldBuild.session,
        (tx) => tx`select public.register_device_token(${oldBuild.token}, 'android')`);

      // v0.22.0: starting a conversation needs reach. Seed exactly the pairs
      // this fixture starts, as tag finds (not contacts, which would also
      // open rows and pictures), as the service role.
      await sql`insert into app_private.tag_finds(finder, found_id)
                values (${sender.id}, ${newBuild.id}), (${sender.id}, ${oldBuild.id})`;

      const [{ id: conversationId }] = await as(sender.id, sender.email, sender.session,
        (tx) => tx`select public.start_group_conversation(${title}, ${[newBuild.id, oldBuild.id]}::uuid[]) as id`);
      const [{ id: messageId }] = await as(sender.id, sender.email, sender.session,
        (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
                   values (${conversationId}, ${sender.id}, 'edge hello') returning id`);

      // What the database says each recipient gets (read without claiming).
      const expected = await sql`select token, user_id::text, conversation_id::text, title, body, shows_itself,
                                        sender, chat
                                   from app_private.push_targets_for_message(${messageId})`;
      assertEquals(expected.length, 2, 'fixture: two recipients on the delivery list');
      for (const t of expected) {
        assertEquals([t.sender, t.chat], [sender.name, title], 'fixture: a group message, preview full');
      }
      assertEquals(
        expected.map((t) => `${t.token}:${t.shows_itself}`).sort(),
        [`${newBuild.token}:true`, `${oldBuild.token}:false`].sort(),
        'fixture: one device of each kind',
      );
      // Who each device belongs to, from the fixture, not from the function.
      const recipientOf: Record<string, string> = {
        [newBuild.token]: newBuild.id,
        [oldBuild.token]: oldBuild.id,
      };

      sent.length = 0;
      pending.length = 0;
      const res = await handler!(new Request('http://localhost/notify-on-message', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ type: 'INSERT', table: 'messages', record: { id: messageId } }),
      }));
      assertEquals(res.status, 204);
      await Promise.all(pending);

      assertEquals(sent.length, 2, `one send per recipient, got ${JSON.stringify(sent)}`);
      for (const s of sent) assert(s.url.includes('/projects/sis-test/'), s.url);

      for (const target of expected) {
        const mine = sent.filter((s) => s.message.token === target.token);
        assertEquals(mine.length, 1, `exactly one send to ${target.token}`);
        const m = mine[0].message;
        const data = m.data as Record<string, unknown>;
        // What the app reads (conversation_id, title, body, and the
        // recipient it is addressed to), as strings -- FCM refuses a data
        // map with any other value type. user_id and message_id are on BOTH shapes: the
        // phone drops a push addressed to someone other than its owner.
        assertEquals(data, {
          conversation_id: target.conversation_id,
          title: target.title,
          body: target.body,
          user_id: target.user_id,
          // The message itself, so the phone's push receipt can be matched
          // to it on the server.
          message_id: messageId,
          sent_at: await sentAtOf(messageId),
          // Who wrote it, so the phone can save the line as a message.
          sender_id: sender.id,
          // 0.30.6: a group message names its sender and the group apart,
          // on both Android shapes.
          sender: target.sender,
          chat: target.chat,
          // 0.30.8: the recipient's own unread total, as a string.
          badge: String(await unreadOf(target.user_id)),
          alert_sound: '1',
          alert_vibration: '1',
        }, `data for ${target.token}`);
        assertEquals(data.conversation_id, conversationId);
        assertEquals(data.user_id, recipientOf[target.token as string],
          `addressed to the device's own member: ${target.token}`);
        assert(data.user_id !== sender.id, 'never addressed to the sender');
        if (target.shows_itself) {
          assert(!('notification' in m), `a device that shows pushes itself gets data only: ${JSON.stringify(m)}`);
          const android = (m.android ?? {}) as Record<string, unknown>;
          assert(!('notification' in android), `nor an Android notification block: ${JSON.stringify(m)}`);
        } else {
          assertEquals(m.notification, { title: target.title, body: target.body },
            `an older build still gets a notification it can show: ${JSON.stringify(m)}`);
        }
      }
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((p) => p.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((p) => p.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((p) => p.email))}`;
      }).catch(() => {});
    }
  },
});

/** POSTs the database webhook for [messageId] as it is deployed; returns the response once the sends are done. */
async function deliver(messageId: string) {
  sent.length = 0;
  pending.length = 0;
  const res = await handler!(new Request('http://localhost/notify-on-message', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ type: 'INSERT', table: 'messages', record: { id: messageId } }),
  }));
  await Promise.all(pending);
  return { status: res.status, text: await res.text() };
}

// 0.28: an iPhone cannot run app code to draw a data-only push, so it gets a
// regular alert: a notification block (the server's wording, so the
// recipient's preview choice holds), the same data map, and an apns block
// that threads it per chat with the default sound. Android is unchanged:
// both Android shapes sit on the same message's delivery list as the
// iPhones, so a function that sends everyone the iOS shape -- or iOS the
// Android one -- fails here. The people who must get nothing are on the same
// message too, each held back by one gate.
Deno.test({
  name: 'one message: iPhones get an alert with apns, both Android shapes are unchanged, and the gates hold on iOS',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = [
      'sender', 'droidnew', 'droidold', 'iosfull', 'iossender', 'iosnone',
      'ioschatmuted', 'iospersonmuted', 'iosrevoked', 'iosdelisted', 'iosdisplaced',
    ];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const sender = p.sender;
    const recipients = people.slice(1);
    const title = `edge-ios-${run}`;
    const text = `edge ios hello ${run}`;
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      // Registered the way each build does, through the RPC.
      const register = (x: typeof sender, platform: string, showsItself: boolean) =>
        asP(x, (tx) => tx`select public.register_device_token(${x.token}, ${platform}, ${showsItself})`);
      await register(p.droidnew, 'android', true);
      await register(p.droidold, 'android', false);
      await register(p.iosfull, 'ios', false);
      await register(p.iossender, 'ios', false);
      // shows_itself means nothing on an iPhone: it still gets the alert.
      await register(p.iosnone, 'ios', true);
      for (const x of [p.ioschatmuted, p.iospersonmuted, p.iosrevoked, p.iosdelisted, p.iosdisplaced]) {
        await register(x, 'ios', false);
      }
      await asP(p.iossender, (tx) => tx`insert into public.notification_settings(preview) values ('sender')`);
      await asP(p.iosnone, (tx) => tx`insert into public.notification_settings(preview) values ('none')`);

      await sql`insert into app_private.tag_finds(finder, found_id)
                select ${sender.id}::uuid, unnest(${recipients.map((r) => r.id)}::uuid[])`;
      const [{ id: conversationId }] = await asP(sender,
        (tx) => tx`select public.start_group_conversation(${title}, ${recipients.map((r) => r.id)}::uuid[]) as id`);

      // Each held-back member fails exactly one gate.
      await asP(p.ioschatmuted, (tx) => tx`insert into public.notification_mutes(kind, target)
                                            values ('conversation', ${conversationId})`);
      await asP(p.iospersonmuted, (tx) => tx`insert into public.notification_mutes(kind, target)
                                              values ('person', ${sender.id})`);
      // Still a member, still holding the device row: only the session is gone.
      await sql`delete from auth.sessions where id = ${p.iosrevoked.session}`;
      // Still a member with a session: only the allowlist entry is gone.
      await sql`delete from app_private.allowlist where email = ${p.iosdelisted.email}`;
      // Signed in on a newer session that has not registered yet: the iPhone's
      // own session is still alive in auth.sessions, only the device moved.
      const newer = crypto.randomUUID();
      await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                values (${newer}, ${p.iosdisplaced.id}, now(), now())`;
      await as(p.iosdisplaced.id, p.iosdisplaced.email, newer, (tx) => tx`select public.activate_session()`);

      const send = (body: string) => asP(sender,
        (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
                   values (${conversationId}, ${sender.id}, ${body}) returning id`);
      const [{ id: messageId }] = await send(text);

      const expected = await sql`select token, user_id::text, conversation_id::text, title, body, platform, shows_itself,
                                        sender, chat
                                   from app_private.push_targets_for_message(${messageId})`;
      const delivered = [p.droidnew, p.droidold, p.iosfull, p.iossender, p.iosnone];
      assertEquals(expected.map((t) => t.token).sort(), delivered.map((x) => x.token).sort(),
        'fixture: the gates leave exactly five devices on the list');
      const target = (x: typeof sender) => expected.find((t) => t.token === x.token)!;
      assertEquals(target(p.iosnone).platform, 'ios', 'fixture: the delivery list says ios');
      assertEquals(target(p.iosnone).shows_itself, true, 'fixture: an iPhone that said it shows pushes itself');

      assertEquals(await deliver(messageId), { status: 204, text: '' }, 'a bare 204');
      assertEquals(sent.length, 5, `one send per delivered device, got ${JSON.stringify(sent)}`);
      const held = [p.ioschatmuted, p.iospersonmuted, p.iosrevoked, p.iosdelisted, p.iosdisplaced].map((x) => x.token);
      for (const s of sent) {
        assert(!held.includes(s.message.token as string), `sent past a gate: ${JSON.stringify(s.message)}`);
      }
      const messageTo = (x: typeof sender) => {
        const mine = sent.filter((s) => s.message.token === x.token);
        assertEquals(mine.length, 1, `exactly one send to ${x.name}`);
        return mine[0].message;
      };
      const badges: Record<string, number> = {};
      for (const x of delivered) badges[x.id] = await unreadOf(x.id);
      const sentAt = await sentAtOf(messageId);
      const dataFor = (x: typeof sender) => {
        const t = target(x);
        return {
          badge: String(badges[x.id]),
          alert_sound: '1',
          alert_vibration: '1',
          user_id: x.id,
          message_id: messageId,
          sent_at: sentAt,
          // Only with the real text (preview full): nothing wrong can be saved.
          ...(x === p.iossender || x === p.iosnone ? {} : { sender_id: sender.id }),
          conversation_id: conversationId,
          title: t.title,
          body: t.body,
          // 0.30.6: only for a group message the recipient may see named.
          ...(t.sender != null && t.chat != null ? { sender: t.sender, chat: t.chat } : {}),
        };
      };
      assertEquals([target(p.droidnew).sender, target(p.droidnew).chat], [sender.name, title],
        'fixture: the group message names sender and group for a full preview');
      assertEquals([target(p.iosnone).sender, target(p.iosnone).chat], [null, null],
        'fixture: preview none names neither');

      // Android, exactly as before 0.28.
      assertEquals(messageTo(p.droidnew), {
        token: p.droidnew.token,
        data: dataFor(p.droidnew),
        android: { priority: 'high' },
      }, 'an Android phone that shows pushes itself: data only, high priority, nothing else');
      assertEquals(messageTo(p.droidold), {
        token: p.droidold.token,
        notification: { title: target(p.droidold).title, body: target(p.droidold).body },
        data: dataFor(p.droidold),
        android: { priority: 'high' },
      }, 'an older Android build: a notification plus data, high priority, no apns');

      // 0.30.6: an iPhone cannot reword a group alert itself, so the server
      // does: the group is the title, each line "Sender: text". With preview
      // none there is no sender or group to name: the old wording stands.
      assertEquals(messageTo(p.iosfull).notification, { title, body: `${sender.name}: ${text}` },
        'iPhone, preview full: titled by the group, the line names the sender');
      assertEquals(messageTo(p.iossender).notification, { title, body: `${sender.name}: Yeni mesaj` },
        'iPhone, preview sender: titled by the group, the sender named, no text');
      assertEquals(messageTo(p.iosnone).notification, { title: 'SIS', body: 'Yeni mesaj' },
        'iPhone, preview none: unchanged');
      for (const x of [p.iosfull, p.iossender, p.iosnone]) {
        const m = messageTo(x);
        const t = target(x);
        // The base map the app reads is exactly as before; sender/chat may
        // ride along only with the server's own values.
        const data = m.data as Record<string, unknown>;
        const base = dataFor(x) as Record<string, unknown>;
        for (const k of ['user_id', 'message_id', 'sent_at', 'conversation_id', 'title', 'body', 'badge']) {
          assertEquals(data[k], base[k], `${x.name}: data.${k}`);
        }
        for (const k of Object.keys(data)) {
          assert(k in base || (k === 'sender' && data[k] === t.sender) || (k === 'chat' && data[k] === t.chat),
            `${x.name}: unexpected data.${k}: ${JSON.stringify(data)}`);
        }
        const apns = m.apns as { payload?: { aps?: unknown } } | undefined;
        assertEquals(apns?.payload?.aps, { 'thread-id': conversationId, sound: 'default', badge: badges[x.id] },
          `${x.name}: threaded per chat, default sound, its own badge (a number): ${JSON.stringify(m)}`);
        assert(!('android' in m), `${x.name}: no android block: ${JSON.stringify(m)}`);
        const raw = JSON.stringify(m);
        assert(!/content[-_]available/i.test(raw), `${x.name}: not a silent push: ${raw}`);
      }
      // The preview each iPhone's member chose is what the alert shows.
      assert(JSON.stringify(messageTo(p.iosfull).notification).includes(text), 'full preview shows the text');
      for (const x of [p.iossender, p.iosnone]) {
        assert(!JSON.stringify(messageTo(x).notification).includes(text),
          `${x.name}: the text stays off the lock screen: ${JSON.stringify(messageTo(x).notification)}`);
      }
      assert(!JSON.stringify(messageTo(p.iosnone).notification).includes(sender.name),
        `preview none: not even who wrote: ${JSON.stringify(messageTo(p.iosnone).notification)}`);

      // The webhook repeated: already claimed, nothing goes out again.
      const again = messageId;
      assertEquals(await deliver(again), { status: 204, text: '' });
      assertEquals(sent.length, 0, `a repeated call sends nothing: ${JSON.stringify(sent)}`);

      // A message older than two minutes (a webhook retried late) goes to nobody.
      const [{ id: staleId }] = await send(`${text} stale`);
      await sql`update public.messages set created_at = now() - interval '3 minutes' where id = ${staleId}`;
      assertEquals(await deliver(staleId), { status: 204, text: '' });
      assertEquals(sent.length, 0, `an old message sends nothing: ${JSON.stringify(sent)}`);
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// 0.30.6, the seam from server to phone. test/fixtures/push/
// android_data_payloads.json is the data map an Android phone that shows
// pushes itself is sent, per case, with the ids replaced by placeholders.
// Here the REAL function's output must equal it; the Dart side
// (test/features/notifications/group_push_display_test.dart) feeds the same
// file through the real background handler. Change either side alone and
// one of the two goes red.
Deno.test({
  name: 'seam: what an Android phone is sent for a group (full, sender, none) and a 1:1 equals the shared fixture',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const fixture = JSON.parse(
      await Deno.readTextFile(new URL('../fixtures/push/android_data_payloads.json', import.meta.url)),
    ) as Record<string, Record<string, string>>;
    const run = Date.now().toString(36);
    const who = ['ann', 'gfull', 'gsender', 'gnone', 'dfull'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `seam-${w}-${run}@edge.test`,
      name: w === 'ann' ? 'Ann Sender' : w,
      token: `edge-seam-${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const asP = <T>(x: typeof p.ann, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
        if (x !== p.ann) {
          await asP(x, (tx) => tx`select public.register_device_token(${x.token}, 'android', true)`);
        }
      }
      await asP(p.gsender, (tx) => tx`insert into public.notification_settings(preview) values ('sender')`);
      await asP(p.gnone, (tx) => tx`insert into public.notification_settings(preview) values ('none')`);
      await sql`insert into app_private.tag_finds(finder, found_id)
                select ${p.ann.id}::uuid, unnest(${people.slice(1).map((r) => r.id)}::uuid[])`;
      const [{ id: group }] = await asP(p.ann, (tx) =>
        tx`select public.start_group_conversation('Edge Team', ${[p.gfull.id, p.gsender.id, p.gnone.id]}::uuid[]) as id`);
      const [{ id: direct }] = await asP(p.ann, (tx) =>
        tx`select public.start_direct_conversation(${p.dfull.id}) as id`);
      const times: Record<string, string> = {}; // message id -> its send time
      const send = async (conversation: string, body: string) => {
        const [{ id }] = await asP(p.ann, (tx) =>
          tx`insert into public.messages(conversation_id, sender_id, body)
             values (${conversation}, ${p.ann.id}, ${body}) returning id`);
        assertEquals(await deliver(id), { status: 204, text: '' });
        times[id as string] = await sentAtOf(id as string);
        return { id: id as string, sent: [...sent] };
      };
      // The ids and the send time are the only run-specific values: put the placeholders back.
      const placeholders = (m: Record<string, unknown>, ids: Record<string, string>) => {
        const data = { ...(m.data as Record<string, string>) };
        for (const [k, v] of Object.entries({ ...ids, sent_at: times[data.message_id] })) {
          assertEquals(data[k], v, `data.${k}`);
          data[k] = `<${k.replace('_id', '')}>`;
        }
        return data;
      };
      const g = await send(group, 'edge seam hello');
      const d = await send(direct, 'edge direct hello');
      const onlyTo = (sends: Sent[], x: typeof p.ann) => {
        const mine = sends.filter((s) => s.message.token === x.token);
        assertEquals(mine.length, 1, `exactly one send to ${x.email}`);
        const m = mine[0].message;
        assertEquals(Object.keys(m).sort(), ['android', 'data', 'token'], `data only: ${JSON.stringify(m)}`);
        return m;
      };
      const ids = (x: typeof p.ann, conversation: string, message: string, full = true) =>
        ({ conversation_id: conversation, user_id: x.id, message_id: message, ...(full ? { sender_id: p.ann.id } : {}) });
      assertEquals(placeholders(onlyTo(g.sent, p.gfull), ids(p.gfull, group, g.id)), fixture.group_full,
        'group, preview full');
      assertEquals(placeholders(onlyTo(g.sent, p.gsender), ids(p.gsender, group, g.id, false)), fixture.group_sender,
        'group, preview sender');
      assertEquals(placeholders(onlyTo(g.sent, p.gnone), ids(p.gnone, group, g.id, false)), fixture.group_none,
        'group, preview none: no sender, no chat');
      const direct1 = placeholders(onlyTo(d.sent, p.dfull), ids(p.dfull, direct, d.id));
      assertEquals(direct1, fixture.direct_full, '1:1: the five keys it always had, plus the badge');
      // As before 0.30.6, plus 0.30.8's badge and the send time: no sender, no chat.
      assertEquals(Object.keys(direct1).sort(), ['alert_sound', 'alert_vibration', 'badge', 'body', 'conversation_id', 'message_id', 'sender_id', 'sent_at', 'title', 'user_id']);
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

Deno.test({
  name: 'sender_id: only with the complete text -- 120 characters carry it, 121 (cut) do not',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['ann', 'dfull'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `cut-${w}-${run}@edge.test`,
      name: w === 'ann' ? 'Ann Sender' : w,
      token: `edge-cut-${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const asP = <T>(x: typeof p.ann, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
        if (x !== p.ann) {
          await asP(x, (tx) => tx`select public.register_device_token(${x.token}, 'android', true)`);
        }
      }
      await sql`insert into app_private.tag_finds(finder, found_id)
                select ${p.ann.id}::uuid, unnest(${people.slice(1).map((r) => r.id)}::uuid[])`;
      const [{ id: direct }] = await asP(p.ann, (tx) =>
        tx`select public.start_direct_conversation(${p.dfull.id}) as id`);
      const send = async (conversation: string, body: string) => {
        const [{ id }] = await asP(p.ann, (tx) =>
          tx`insert into public.messages(conversation_id, sender_id, body)
             values (${conversation}, ${p.ann.id}, ${body}) returning id`);
        assertEquals(await deliver(id), { status: 204, text: '' });
        return { id: id as string, sent: [...sent] };
      };
      const whole = 'a'.repeat(120);
      const long = 'b'.repeat(121);
      const dataOf = (s: { sent: Sent[] }) => {
        const mine = s.sent.filter((x) => x.message.token === p.dfull.token);
        assertEquals(mine.length, 1, `exactly one send: ${JSON.stringify(s.sent)}`);
        return mine[0].message.data as Record<string, string>;
      };
      const w = await send(direct, whole);
      assertEquals(dataOf(w).body, whole, 'fixture: 120 characters arrive whole');
      assertEquals(dataOf(w).sender_id, p.ann.id, '120 characters: the complete text, so the sender id rides along');
      const c = await send(direct, long);
      assertEquals(dataOf(c).body, 'b'.repeat(119) + '…', 'fixture: 121 characters are cut to 119 plus an ellipsis');
      assert(!('sender_id' in dataOf(c)), `a cut body carries no sender id, so the phone never saves it cut: ${JSON.stringify(dataOf(c))}`);
      const deliverData = async (id: string) => {
        assertEquals(await deliver(id), { status: 204, text: '' });
        return dataOf({ sent: [...sent] });
      };
      // A photo without a caption: the push body is a label, messages.body is ''.
      const photoId = crypto.randomUUID();
      await sql`insert into public.messages(id, conversation_id, sender_id, body, attachment_path)
                values (${photoId}, ${direct}, ${p.ann.id}, '', ${`${direct}/${photoId}/p.jpg`})`;
      const ph = await deliverData(photoId);
      assert(ph.body !== '', `fixture: a photo push has a label body: ${JSON.stringify(ph)}`);
      assert(!('sender_id' in ph), `a label is not the message text: no sender id: ${JSON.stringify(ph)}`);
      // A contact: the push body is a label plus the name, messages.body is name + phone.
      const [{ id: contactId }] = await sql`insert into public.messages(conversation_id, sender_id, body, contact)
                values (${direct}, ${p.ann.id}, ${'Zed Quill\n5551234567'}, true) returning id`;
      const ct = await deliverData(contactId);
      assert(ct.body.endsWith('Zed Quill'), `fixture: a contact push names the contact: ${JSON.stringify(ct)}`);
      assert(!('sender_id' in ct), `a contact label is not the message text: no sender id: ${JSON.stringify(ct)}`);
      // A contact whose long name the label cuts to 60 characters.
      const [{ id: longContactId }] = await sql`insert into public.messages(conversation_id, sender_id, body, contact)
                values (${direct}, ${p.ann.id}, ${'Q'.repeat(500) + '\n5551234567'}, true) returning id`;
      const lc = await deliverData(longContactId);
      assert(lc.body.endsWith('Q'.repeat(60)) && !lc.body.endsWith('Q'.repeat(61)), `fixture: the name is cut to 60: ${JSON.stringify(lc)}`);
      assert(!('sender_id' in lc), `a cut contact label carries no sender id: ${JSON.stringify(lc)}`);
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// The contract's group test is `chat != null && sender != null`: a row with
// neither column at all (the old schema) is not a group, and every shape
// falls back to the server's title/body exactly as before 0.30.6.
Deno.test({
  name: 'old schema: rows without sender/chat send the pre-0.30.6 shapes on Android and iOS',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['ann', 'droidnew', 'droidold', 'iphone'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `old-${w}-${run}@edge.test`,
      name: `Old ${w}`,
      token: `edge-old-${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const asP = <T>(x: typeof p.ann, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      const register = (x: typeof p.ann, platform: string, showsItself: boolean) =>
        asP(x, (tx) => tx`select public.register_device_token(${x.token}, ${platform}, ${showsItself})`);
      await register(p.droidnew, 'android', true);
      await register(p.droidold, 'android', false);
      await register(p.iphone, 'ios', false);
      await sql`insert into app_private.tag_finds(finder, found_id)
                select ${p.ann.id}::uuid, unnest(${people.slice(1).map((r) => r.id)}::uuid[])`;
      const [{ id: group }] = await asP(p.ann, (tx) =>
        tx`select public.start_group_conversation(${`old-${run}`}, ${people.slice(1).map((r) => r.id)}::uuid[]) as id`);
      const [{ id: messageId }] = await asP(p.ann, (tx) =>
        tx`insert into public.messages(conversation_id, sender_id, body)
           values (${group}, ${p.ann.id}, 'old schema hello') returning id`);
      const expected = await sql`select token, title, body
                                   from app_private.push_targets_for_message(${messageId})`;
      const t = (x: typeof p.ann) => expected.find((r) => r.token === x.token)!;

      oldSchema = true;
      try {
        assertEquals(await deliver(messageId), { status: 204, text: '' });
      } finally {
        oldSchema = false;
      }
      assertEquals(sent.length, 3, JSON.stringify(sent));
      const to = (x: typeof p.ann) => sent.find((s) => s.message.token === x.token)!.message;
      const sentAt = await sentAtOf(messageId);
      const data = (x: typeof p.ann) => ({
        user_id: x.id,
        message_id: messageId,
        sent_at: sentAt,
        sender_id: p.ann.id,
        conversation_id: group,
        title: t(x).title,
        body: t(x).body,
        alert_sound: '1',
        alert_vibration: '1',
      });
      assertEquals(to(p.droidnew), { token: p.droidnew.token, data: data(p.droidnew), android: { priority: 'high' } });
      assertEquals(to(p.droidold), {
        token: p.droidold.token,
        notification: { title: t(p.droidold).title, body: t(p.droidold).body },
        data: data(p.droidold),
        android: { priority: 'high' },
      });
      assertEquals(to(p.iphone).notification, { title: t(p.iphone).title, body: t(p.iphone).body },
        `iPhone: the server's own wording, not a group rewording: ${JSON.stringify(to(p.iphone))}`);
      assertEquals(to(p.iphone).data, data(p.iphone));
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// 0.30.8: the badge is the recipient's own unread total. Here the two
// recipients and the sender all have different totals before the message
// (Cat sent Bob and Ann three messages elsewhere), so a function that sends
// one shared number, the sender's, or none at all fails here.
Deno.test({
  name: 'badge: each recipient gets their own unread total, not the sender\'s and not each other\'s',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['ann', 'bob', 'cat'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `badge-${w}-${run}@edge.test`,
      name: `Badge ${w}`,
      token: `edge-badge-${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const asP = <T>(x: typeof p.ann, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      await asP(p.bob, (tx) => tx`select public.register_device_token(${p.bob.token}, 'android', true)`);
      await asP(p.cat, (tx) => tx`select public.register_device_token(${p.cat.token}, 'ios', false)`);
      await sql`insert into app_private.tag_finds(finder, found_id)
                values (${p.ann.id}, ${p.bob.id}), (${p.ann.id}, ${p.cat.id}),
                       (${p.cat.id}, ${p.ann.id}), (${p.cat.id}, ${p.bob.id})`;
      // Before the message: Bob and Ann each have three unread from Cat, Cat none.
      const [{ id: other }] = await asP(p.cat, (tx) =>
        tx`select public.start_group_conversation(${`badge-other-${run}`}, ${[p.ann.id, p.bob.id]}::uuid[]) as id`);
      for (let i = 0; i < 3; i++) {
        await asP(p.cat, (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
                                     values (${other}, ${p.cat.id}, ${`earlier ${i}`})`);
      }
      const [{ id: group }] = await asP(p.ann, (tx) =>
        tx`select public.start_group_conversation(${`badge-${run}`}, ${[p.bob.id, p.cat.id]}::uuid[]) as id`);
      const [{ id: messageId }] = await asP(p.ann, (tx) =>
        tx`insert into public.messages(conversation_id, sender_id, body)
           values (${group}, ${p.ann.id}, 'badge hello') returning id`);
      const bob = await unreadOf(p.bob.id);
      const cat = await unreadOf(p.cat.id);
      const ann = await unreadOf(p.ann.id);
      // The fixture itself: three different totals, else the test proves nothing.
      assert(bob > 0 && cat > 0, `both recipients have unread: bob ${bob}, cat ${cat}`);
      assert(bob !== cat && bob !== ann && cat !== ann, `distinct totals: bob ${bob}, cat ${cat}, ann ${ann}`);
      // Each recipient reads the same count back through the app's own call.
      assertEquals((await asP(p.bob, (tx) => tx`select public.unread_total()::int as n`))[0].n, bob);
      assertEquals((await asP(p.cat, (tx) => tx`select public.unread_total()::int as n`))[0].n, cat);

      assertEquals(await deliver(messageId), { status: 204, text: '' });
      assertEquals(sent.length, 2, JSON.stringify(sent));
      // deno-lint-ignore no-explicit-any
      const to = (x: typeof p.ann) => sent.find((s) => s.message.token === x.token)!.message as any;
      assertEquals(to(p.bob).data?.badge, String(bob), `Bob: his own total, a string: ${JSON.stringify(to(p.bob))}`);
      assertEquals(to(p.cat).data?.badge, String(cat), `Cat: her own total, a string: ${JSON.stringify(to(p.cat))}`);
      const aps = to(p.cat).apns?.payload?.aps;
      assertEquals(aps?.badge, cat, `Cat's iPhone: the icon badge is her own total, a number: ${JSON.stringify(aps)}`);
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// ---------------------------------------------------------------------------
// 0.30.12: the Google access token is minted once and reused. Contract: kept
// at module scope; refreshed 5 minutes before it expires (expires_in, 3600 s
// when Google leaves it out); a 401 from FCM re-mints once and retries once,
// a second 401 is the error 'fcm 401'; sends that need a token at the same
// time share one mint; the token's text is never logged.
//
// Each test loads its own copy of the function (a fresh module, so a fresh
// cache), drives a real message through the real database, and watches the
// two Google endpoints and every console line.

/** A fresh copy of the deployed function, with an empty token cache. */
async function freshFunction() {
  await import(`../../supabase/functions/notify-on-message/index.ts?fresh=${crypto.randomUUID()}`);
}

/** A group where [n] recipients each have one Android device. */
async function groupOf(n: number) {
  const run = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
  const people = Array.from({ length: n + 1 }, (_, i) => ({
    id: crypto.randomUUID(),
    session: crypto.randomUUID(),
    email: `tok-${i}-${run}@edge.test`,
    name: `Tok ${i}`,
    token: `edge-tok-${i}-${run}`.padEnd(16, '0'),
  }));
  const [sender, ...recipients] = people;
  for (const x of people) {
    await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
              values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
    await sql`insert into app_private.allowlist(email) values (${x.email})`;
    await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
              values (${x.session}, ${x.id}, now(), now())`;
    await as(x.id, x.email, x.session, (tx) => tx`select public.activate_session()`);
  }
  for (const r of recipients) {
    await as(r.id, r.email, r.session, (tx) => tx`select public.register_device_token(${r.token}, 'android', true)`);
    await sql`insert into app_private.tag_finds(finder, found_id) values (${sender.id}, ${r.id})`;
  }
  const [{ id: conversationId }] = await as(sender.id, sender.email, sender.session,
    (tx) => tx`select public.start_group_conversation(${`tok-${run}`}, ${recipients.map((r) => r.id)}::uuid[]) as id`);
  return {
    async message(body = 'token test'): Promise<string> {
      const [{ id }] = await as(sender.id, sender.email, sender.session,
        (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
                   values (${conversationId}, ${sender.id}, ${body}) returning id`);
      return id as string;
    },
    async cleanup() {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    },
  };
}

/** Posts the webhook for [messageId]; waits for every background send, failed ones included. */
async function deliverSettled(messageId: string) {
  pending.length = 0;
  const res = await handler!(new Request('http://localhost/notify-on-message', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ type: 'INSERT', table: 'messages', record: { id: messageId } }),
  }));
  const text = await res.text();
  const settled = await Promise.allSettled([...pending]);
  const errors = settled.flatMap((r) => r.status === 'rejected' ? [String(r.reason?.message ?? r.reason)] : []);
  return { status: res.status, text, errors };
}

/** Every console line written while [body] runs, and its result. */
async function logged<T>(body: () => Promise<T>): Promise<{ lines: string[]; value: T }> {
  const lines: string[] = [];
  const kinds = ['log', 'info', 'warn', 'error', 'debug'] as const;
  const saved = kinds.map((k) => console[k]);
  for (const k of kinds) {
    console[k] = (...args: unknown[]) => {
      lines.push(args.map((a) => (typeof a === 'string' ? a : (() => {
        try { return a instanceof Error ? `${a.message} ${a.stack}` : JSON.stringify(a); } catch { return String(a); }
      })())).join(' '));
    };
  }
  try {
    return { lines, value: await body() };
  } finally {
    kinds.forEach((k, i) => (console[k] = saved[i]));
  }
}

/** Moves the function's clock: Date.now, new Date() and performance.now. */
function shiftClock() {
  const RealDate = Date;
  const realPerf = performance.now.bind(performance);
  let offset = 0;
  class ShiftedDate extends RealDate {
    constructor(...args: unknown[]) {
      if (args.length === 0) super(RealDate.now() + offset);
      // deno-lint-ignore no-explicit-any
      else super(...(args as [any]));
    }
    static override now() { return RealDate.now() + offset; }
  }
  globalThis.Date = ShiftedDate as DateConstructor;
  performance.now = () => realPerf() + offset;
  return {
    advance(ms: number) { offset += ms; },
    restore() {
      globalThis.Date = RealDate;
      performance.now = realPerf;
    },
  };
}

function resetGoogle() {
  mints = 0;
  mintGate = null;
  mintExtra = { expires_in: 3600 };
  fcmRefusals = 0;
  fcmAttempts.length = 0;
  sent.length = 0;
}

const tokenLeaks = (lines: string[]) => lines.filter((l) => l.includes(tokenPrefix));

Deno.test({
  name: 'token: one mint serves many sends, to many recipients, across messages',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(3);
    try {
      await freshFunction();
      resetGoogle();
      const { lines } = await logged(async () => {
        for (let i = 0; i < 3; i++) {
          const r = await deliverSettled(await g.message(`many ${i}`));
          assertEquals(r.status, 204, JSON.stringify(r));
        }
      });
      assertEquals(sent.length, 9, 'three messages to three recipients');
      assertEquals(mints, 1, 'one mint for every send');
      assertEquals(new Set(fcmAttempts).size, 1, `one token used throughout: ${fcmAttempts.length} sends`);
      assertEquals(tokenLeaks(lines), [], 'the token was logged');
    } finally {
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'token: refreshed 5 minutes before it expires, not earlier',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    const clock = shiftClock();
    try {
      await freshFunction();
      resetGoogle();
      mintExtra = { expires_in: 600 }; // ten minutes: refresh due after five
      await deliverSettled(await g.message('t0'));
      assertEquals(mints, 1);

      clock.advance(4 * 60_000);
      await deliverSettled(await g.message('t4'));
      assertEquals(mints, 1, 'six minutes left: still good');

      clock.advance(2 * 60_000);
      await deliverSettled(await g.message('t6'));
      assertEquals(mints, 2, 'four minutes left: inside the margin, re-minted');
      assertEquals(sent.length, 3);
      assert(fcmAttempts[2] !== fcmAttempts[0], 'the last send used the new token');
    } finally {
      clock.restore();
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'token: without expires_in it lasts 3600 s, less the margin',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    const clock = shiftClock();
    try {
      await freshFunction();
      resetGoogle();
      mintExtra = {};
      await deliverSettled(await g.message('d0'));
      clock.advance(50 * 60_000);
      await deliverSettled(await g.message('d50'));
      assertEquals(mints, 1, 'ten minutes left of the default hour');
      clock.advance(7 * 60_000);
      await deliverSettled(await g.message('d57'));
      assertEquals(mints, 2, 'three minutes left: re-minted');
      assertEquals(sent.length, 3);
    } finally {
      clock.restore();
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'token: a 401 re-mints once and retries once; the push goes out',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    try {
      await freshFunction();
      resetGoogle();
      await deliverSettled(await g.message('warm'));
      assertEquals(mints, 1);
      fcmAttempts.length = 0;
      sent.length = 0;

      fcmRefusals = 1; // Google revoked the cached token
      const { lines, value: r } = await logged(async () => deliverSettled(await g.message('after revoke')));
      assertEquals(r.status, 204, JSON.stringify(r));
      assertEquals(mints, 2, 'one re-mint');
      assertEquals(fcmAttempts.length, 2, 'the refused send and one retry');
      assert(fcmAttempts[1] !== fcmAttempts[0], 'the retry carries the new token');
      assertEquals(sent.length, 1, 'the push went out');
      assertEquals(tokenLeaks(lines), [], 'the token was logged');
    } finally {
      await g.cleanup();
    }
  },
});

Deno.test({
  name: "token: a second 401 is the error 'fcm 401', with no further retry and no token in the logs",
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    try {
      await freshFunction();
      resetGoogle();
      fcmRefusals = 5;
      const { lines, value: r } = await logged(async () => deliverSettled(await g.message('refused')));
      assertEquals(fcmAttempts.length, 2, `one send and one retry, no more: ${fcmAttempts.length}`);
      assertEquals(mints, 2, 'the first mint and one re-mint');
      assertEquals(sent.length, 0);
      const everything = [r.text, ...r.errors, ...lines].join('\n');
      // The refused send counts as failed, not delivered. (The 'fcm 401'
      // error itself is internal: the function reports per-message counts.)
      assert(/sent 0 of 1/.test(everything) || everything.includes('fcm 401'),
        `the refused send was not reported as failed: ${everything}`);
      assertEquals(tokenLeaks([everything]), [], 'the token was logged');
    } finally {
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'token: sends that need a token at the same time share one mint',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(2);
    try {
      await freshFunction();
      resetGoogle();
      let open!: () => void;
      mintGate = new Promise<void>((resolve) => (open = resolve));
      const ids = [await g.message('together 1'), await g.message('together 2')];
      pending.length = 0;
      const post = (id: string) => handler!(new Request('http://localhost/notify-on-message', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ type: 'INSERT', table: 'messages', record: { id } }),
      }));
      const both = Promise.allSettled(ids.map(post));
      // Let both reach the token endpoint before Google answers.
      await new Promise((resolve) => setTimeout(resolve, 1500));
      open();
      await both;
      for (let seen = -1; seen !== pending.length;) {
        seen = pending.length;
        await Promise.allSettled([...pending]);
      }
      assertEquals(mints, 1, 'concurrent sends minted separately');
      assertEquals(sent.length, 4, 'two messages to two recipients');
    } finally {
      mintGate = null;
      await g.cleanup();
    }
  },
});

// Update 2 step 12: the picture in a notification. For a photo, or a video
// with a duration, whose small picture '<attachment_path>.t' exists, the data
// map carries thumb_url (a signed link to exactly that object, valid 600 s)
// and thumb_kind ('photo' | 'video'); an iPhone's aps then carries
// mutable-content: 1 so its Notification Service Extension can fetch it.
// Nothing of that for a text, for a recipient whose preview is not 'full',
// or for an old photo that has no .t. Failing to sign the link must never
// hold the text back: the push goes out without a picture.
Deno.test({
  name: 'picture: photo and video carry a signed link to the .t only; text, preview sender and old photos carry none',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['sender', 'droid', 'ios', 'droidsender', 'iossender'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `pic${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-pic${w}-${run}`.padEnd(16, '0'),
    }));
    const p = Object.fromEntries(who.map((w, i) => [w, people[i]]));
    const sender = p.sender;
    const recipients = people.slice(1);
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    const storage = `${apiUrl}/storage/v1/object`;
    const svc = { apikey: serviceKey, authorization: `Bearer ${serviceKey}` };
    const uploaded: string[] = [];
    // Uploads [bytes] at [path] for real, owned by the sender (messages_send checks the owner).
    const upload = async (path: string, bytes: Uint8Array) => {
      const res = await realFetch(`${storage}/attachments/${path}`, {
        method: 'POST',
        headers: { ...svc, 'content-type': 'image/jpeg', 'x-upsert': 'true' },
        body: bytes,
      });
      assertEquals(res.status, 200, `fixture: upload ${path}: ${await res.text()}`);
      uploaded.push(path);
      await sql`update storage.objects set owner_id = ${sender.id} where bucket_id = 'attachments' and name = ${path}`;
    };
    const original = new Uint8Array(4096).fill(7);
    const small = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4, 0xff, 0xd9]);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      const register = (x: typeof sender, platform: string) =>
        asP(x, (tx) => tx`select public.register_device_token(${x.token}, ${platform}, true)`);
      await register(p.droid, 'android');
      await register(p.ios, 'ios');
      await register(p.droidsender, 'android');
      await register(p.iossender, 'ios');
      for (const x of [p.droidsender, p.iossender]) {
        await asP(x, (tx) => tx`insert into public.notification_settings(preview) values ('sender')`);
      }
      await sql`insert into app_private.tag_finds(finder, found_id)
                select ${sender.id}::uuid, unnest(${recipients.map((r) => r.id)}::uuid[])`;
      const [{ id: conv }] = await asP(sender,
        (tx) => tx`select public.start_group_conversation(${`edge-pic-${run}`}, ${recipients.map((r) => r.id)}::uuid[]) as id`);

      // the messages, each with its own id and path
      const photoId = crypto.randomUUID();
      const photoPath = `${conv}/${photoId}/pic.jpg`;
      await upload(photoPath, original);
      await upload(`${photoPath}.t`, small);
      const videoId = crypto.randomUUID();
      const videoPath = `${conv}/${videoId}/clip.mp4`;
      await upload(videoPath, original);
      await upload(`${videoPath}.t`, small);
      const oldId = crypto.randomUUID();
      const oldPath = `${conv}/${oldId}/old.jpg`;
      await upload(oldPath, original); // an old photo: no .t was ever uploaded
      const insertPhoto = (id: string, path: string) => asP(sender,
        (tx) => tx`insert into public.messages(id, conversation_id, sender_id, body, attachment_path)
                   values (${id}, ${conv}, ${sender.id}, '', ${path})`);
      await insertPhoto(photoId, photoPath);
      await insertPhoto(oldId, oldPath);
      await asP(sender, (tx) => tx`insert into public.messages(id, conversation_id, sender_id, body, attachment_path,
                                     attachment_name, attachment_mime, attachment_size, attachment_duration_ms)
                                   values (${videoId}, ${conv}, ${sender.id}, '', ${videoPath},
                                           'clip.mp4', 'video/mp4', 4096, 41000)`);
      const [{ id: textId }] = await asP(sender, (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
                                                            values (${conv}, ${sender.id}, 'pic words') returning id`);

      const to = (x: typeof sender) => {
        const mine = sent.filter((s) => s.message.token === x.token);
        assertEquals(mine.length, 1, `exactly one send to ${x.name}: ${JSON.stringify(sent)}`);
        return mine[0].message;
      };
      const dataOf = (x: typeof sender) => to(x).data as Record<string, string>;
      const apsOf = (x: typeof sender) =>
        ((to(x).apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps ?? {});
      // The link must be a signed link to exactly [path], for 600 s, and serve its bytes.
      const checkLink = async (data: Record<string, string>, path: string, why: string) => {
        const url = data.thumb_url;
        assert(typeof url === 'string' && url.length > 0, `${why}: thumb_url missing`);
        const u = new URL(url);
        assertEquals(decodeURIComponent(u.pathname).endsWith(`/object/sign/attachments/${path}`), true,
          `${why}: signs exactly ${path}: ${url}`);
        const token = u.searchParams.get('token') ?? '';
        const claims = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
        assertEquals(claims.exp - claims.iat, 600, `${why}: valid 600 s: ${JSON.stringify(claims)}`);
        // Fetched through the local stack: the same path and token.
        const res = await realFetch(`${apiUrl}/storage/v1${u.pathname.replace(/^.*\/storage\/v1/, '')}${u.search}`);
        assertEquals(res.status, 200, `${why}: the link serves`);
        assertEquals(new Uint8Array(await res.arrayBuffer()), small, `${why}: the small picture, never the full file`);
      };

      // 1 a photo
      assertEquals(await deliver(photoId), { status: 204, text: '' });
      assertEquals(sent.length, 4, `one send per recipient: ${JSON.stringify(sent)}`);
      for (const x of [p.droid, p.ios]) {
        assertEquals(dataOf(x).thumb_kind, 'photo', `${x.name}: a photo's picture`);
        await checkLink(dataOf(x), `${photoPath}.t`, `${x.name} photo`);
      }
      assertEquals(apsOf(p.ios)['mutable-content'], 1, 'the iPhone may fetch the picture before showing');
      for (const x of [p.droidsender, p.iossender]) {
        assert(!('thumb_url' in dataOf(x)) && !('thumb_kind' in dataOf(x)),
          `${x.name}: preview sender gets no picture: ${JSON.stringify(to(x))}`);
      }
      assert(!('mutable-content' in apsOf(p.iossender)), `preview sender: no mutable-content: ${JSON.stringify(to(p.iossender))}`);

      // 2 a video with a duration
      assertEquals(await deliver(videoId), { status: 204, text: '' });
      for (const x of [p.droid, p.ios]) {
        assertEquals(dataOf(x).thumb_kind, 'video', `${x.name}: a video's poster`);
        await checkLink(dataOf(x), `${videoPath}.t`, `${x.name} video`);
      }
      assertEquals(apsOf(p.ios)['mutable-content'], 1, 'a video: mutable-content too');

      // 3 an old photo, no .t: text only
      assertEquals(await deliver(oldId), { status: 204, text: '' });
      assertEquals(sent.length, 4, `an old photo still notifies everyone: ${JSON.stringify(sent)}`);
      for (const x of [p.droid, p.ios]) {
        assert(!('thumb_url' in dataOf(x)) && !('thumb_kind' in dataOf(x)),
          `${x.name}: no .t, no picture: ${JSON.stringify(to(x))}`);
      }
      assert(!('mutable-content' in apsOf(p.ios)), `no .t: no mutable-content: ${JSON.stringify(to(p.ios))}`);

      // 4 a text
      assertEquals(await deliver(textId), { status: 204, text: '' });
      assert(!('thumb_url' in dataOf(p.droid)), `a text has no picture: ${JSON.stringify(to(p.droid))}`);
      assert(!('mutable-content' in apsOf(p.ios)), `a text: no mutable-content: ${JSON.stringify(to(p.ios))}`);

      // 5 storage refuses to sign: the text still goes out, without a picture
      const brokenId = crypto.randomUUID();
      const brokenPath = `${conv}/${brokenId}/pic.jpg`;
      await upload(brokenPath, original);
      await upload(`${brokenPath}.t`, small);
      await insertPhoto(brokenId, brokenPath);
      const stub = globalThis.fetch;
      globalThis.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
        const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
        if (url.includes('/storage/v1/')) return Promise.resolve(Response.json({ error: 'down' }, { status: 500 }));
        return stub(input, init);
      };
      try {
        assertEquals((await deliver(brokenId)).status, 204);
      } finally {
        globalThis.fetch = stub;
      }
      assertEquals(sent.length, 4, `storage down: every recipient still notified: ${JSON.stringify(sent)}`);
      for (const x of [p.droid, p.ios]) {
        assert(!('thumb_url' in dataOf(x)), `${x.name}: no link when signing failed: ${JSON.stringify(to(x))}`);
        assertEquals(dataOf(x).message_id, brokenId, `${x.name}: the message itself still arrives`);
      }
      assert(!('mutable-content' in apsOf(p.ios)), `signing failed: no mutable-content: ${JSON.stringify(to(p.ios))}`);

      // 6 storage is slow (stalls 20 s): the picture must not hold the text
      // back -- every recipient is sent the message within 5 s.
      const slowId = crypto.randomUUID();
      const slowPath = `${conv}/${slowId}/pic.jpg`;
      await upload(slowPath, original);
      await upload(`${slowPath}.t`, small);
      await insertPhoto(slowId, slowPath);
      let release = () => {};
      const stalled = new Promise<void>((r) => (release = r));
      const stallTimer = setTimeout(() => release(), 20_000);
      globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
        const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
        if (url.includes('/storage/v1/')) await stalled;
        return stub(input, init);
      };
      sent.length = 0;
      pending.length = 0;
      let atDeadline = 0;
      try {
        const res = handler!(new Request('http://localhost/notify-on-message', {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ type: 'INSERT', table: 'messages', record: { id: slowId } }),
        }));
        const deadline = Date.now() + 5_000;
        while (Date.now() < deadline && sent.length < 4) await new Promise((r) => setTimeout(r, 50));
        atDeadline = sent.length;
        release();
        await res;
        await Promise.all(pending);
      } finally {
        release();
        clearTimeout(stallTimer);
        globalThis.fetch = stub;
      }
      assertEquals(atDeadline, 4, `storage stalled: the text waited for the picture (${atDeadline} of 4 sent within 5 s)`);
      for (const x of [p.droid, p.ios]) {
        assert(!('thumb_url' in dataOf(x)), `${x.name}: a link that timed out is not sent: ${JSON.stringify(to(x))}`);
      }
    } finally {
      for (const path of uploaded) {
        await realFetch(`${storage}/attachments/${path}`, { method: 'DELETE', headers: svc }).then((r) => r.body?.cancel()).catch(() => {});
      }
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// Private Chats step 4a: push_targets says `encrypted` per message. An
// encrypted message carries data.encrypted = 'true' (a string: FCM data is
// string-only) and, on an iPhone, the SIS_MESSAGE_LOCKED category; a plain
// one carries no `encrypted` key and SIS_MESSAGE. Both from the same sender to
// the same two phones, so a function that ignores the flag fails one side.
Deno.test({
  name: 'encrypted: data.encrypted is the string true and iOS gets SIS_MESSAGE_LOCKED; plain has neither',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['sender', 'droid', 'ios'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `enc${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-enc${w}-${run}`.padEnd(16, '0'),
    }));
    const [sender, droid, ios] = people;
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    const key = async (s: string) =>
      btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))))
        .replace(/=+$/, '');
    const sig = async (s: string) =>
      btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest('SHA-512', new TextEncoder().encode(s)))))
        .replace(/=+$/, '');
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
        const [i, s, g, o, f] = await Promise.all([key(`${x.email}I`), key(`${x.email}S`), sig(x.email),
          key(`${x.email}1`), key(`${x.email}F`)]);
        await asP(x, (tx) => tx`select public.publish_olm_keys(${i}, ${s}, ${g}, ${[o]}::text[], ${f})`);
      }
      await asP(droid, (tx) => tx`select public.register_device_token(${droid.token}, 'android', true)`);
      await asP(ios, (tx) => tx`select public.register_device_token(${ios.token}, 'ios', true)`);
      await sql`insert into app_private.tag_finds(finder, found_id) values (${sender.id}, ${droid.id}), (${sender.id}, ${ios.id})`;
      const start = async (x: typeof sender) => {
        const [{ id }] = await asP(sender, (tx) => tx`select public.start_direct_conversation(${x.id}) as id`);
        return id as string;
      };
      const toDroid = await start(droid);
      const toIos = await start(ios);
      const send = async (conv: string, body: string, ciphertext: string | null) => {
        const [{ id }] = await asP(sender, (tx) => tx`insert into public.messages(conversation_id, sender_id, body, ciphertext, olm_type)
          values (${conv}, ${sender.id}, ${body}, ${ciphertext}, ${ciphertext === null ? null : 1}) returning id`);
        return id as string;
      };
      const only = () => {
        assertEquals(sent.length, 1, `exactly one send: ${JSON.stringify(sent)}`);
        const m = sent[0].message;
        return {
          data: m.data as Record<string, unknown>,
          aps: ((m.apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps ?? {}),
          raw: JSON.stringify(m),
        };
      };

      // plain first (an encrypted 1:1 takes no plain text afterwards)
      for (const [conv, x] of [[toDroid, droid], [toIos, ios]] as const) {
        assertEquals(await deliver(await send(conv, 'enc plain words', null)), { status: 204, text: '' });
        const { data, aps, raw } = only();
        assertEquals(sent[0].message.token, x.token);
        assert(!('encrypted' in data), `${x.name} plain: no encrypted key: ${raw}`);
        assert(!('category' in aps), `${x.name} plain: the category was SIS_MESSAGE (checked and removed): ${raw}`);
      }
      // then encrypted
      for (const [conv, x] of [[toDroid, droid], [toIos, ios]] as const) {
        assertEquals(await deliver(await send(conv, '🔒 Encrypted message', 'QUFBQUFB')), { status: 204, text: '' });
        const { data, aps, raw } = only();
        assertEquals(sent[0].message.token, x.token);
        assertEquals(data.encrypted, 'true', `${x.name} encrypted: data.encrypted is the string 'true': ${raw}`);
        // 4b: preview full, small message: the ciphertext travels as data.ct
        // only, never in a visible field.
        assertEquals([data.ct, data.ot], ['QUFBQUFB', '1'], `${x.name}: ct and ot in data: ${raw}`);
        const { ct: _ct, ...rest } = data;
        assert(!JSON.stringify({ ...sent[0].message, data: rest }).includes('QUFBQUFB'),
          `${x.name}: the ciphertext appears only as data.ct: ${raw}`);
        if (x === ios) assertEquals(aps.category, 'SIS_MESSAGE_LOCKED', `iPhone: the locked category: ${raw}`);
        if (x === ios) assertEquals(aps['mutable-content'], 1, `iPhone: mutable-content on an encrypted push: ${raw}`);
      }
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

// Test that iPhone 1:1 plain pushes get mutable-content 1,
// group pushes and Android pushes remain unchanged.
// This test mirrors the existing encrypted test but focuses on
// the mutable-content flag and apns payload structure.

Deno.test({
  name: 'delivered tick: an iPhone 1:1 plain push gets mutable-content 1; a group push and Android stay unchanged',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['sender', 'droid', 'ios'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `dt${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-dt${w}-${run}`.padEnd(16, '0'),
    }));
    const [sender, droid, ios] = people;
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      await asP(droid, (tx) => tx`select public.register_device_token(${droid.token}, 'android', true)`);
      await asP(ios, (tx) => tx`select public.register_device_token(${ios.token}, 'ios', true)`);
      await sql`insert into app_private.tag_finds(finder, found_id) values (${sender.id}, ${droid.id}), (${sender.id}, ${ios.id})`;
      const start = async (x: typeof sender) => {
        const [{ id }] = await asP(sender, (tx) => tx`select public.start_direct_conversation(${x.id}) as id`);
        return id as string;
      };
      const toDroid = await start(droid);
      const toIos = await start(ios);
      const grp = (await asP(sender, (tx) => tx`select public.start_group_conversation(${`edge-dt-${run}`}, ${[droid.id, ios.id]}::uuid[]) as id`))[0].id as string;
      const send = async (conv: string, body: string) => {
        const [{ id }] = await asP(sender, (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
          values (${conv}, ${sender.id}, ${body}) returning id`);
        return id as string;
      };
      const apsOf = (m: Record<string, unknown>) => ((m.apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps ?? {});
      const to = (x: typeof sender) => {
        const mine = sent.filter((s) => s.message.token === x.token);
        assertEquals(mine.length, 1, `exactly one send to ${x.name}: ${JSON.stringify(sent)}`);
        return mine[0].message;
      };
      const baseKeys = ['alert_sound', 'alert_vibration', 'badge', 'body', 'conversation_id', 'message_id', 'sender_id', 'sent_at', 'title', 'user_id'];

      // iPhone 1:1 plain
      const id1 = await send(toIos, 'dt plain words');
      assertEquals(await deliver(id1), { status: 204, text: '' });
      assertEquals(sent.length, 1);
      const m = to(ios);
      const raw = JSON.stringify(m);
      assertEquals(apsOf(m), { 'thread-id': toIos, sound: 'default', badge: await unreadOf(ios.id), 'mutable-content': 1 }, `iPhone 1:1: mutable-content 1, nothing else new: ${raw}`);
      assertEquals(Object.keys(m.data as Record<string, unknown>).sort(), baseKeys, `no new data keys: ${raw}`);
      assert(!/content[-_]available/i.test(raw), `not a silent push: ${raw}`);
      assert(!('android' in m), raw);

      // Android 1:1 plain
      const id2 = await send(toDroid, 'dt plain words');
      assertEquals(await deliver(id2), { status: 204, text: '' });
      const d = to(droid);
      assertEquals(Object.keys(d.data as Record<string, unknown>).sort(), baseKeys);
      assert(!('apns' in d), `Android: no apns: ${JSON.stringify(d)}`);
      assertEquals(d.android, { priority: 'high' });

      // Group plain
      const id3 = await send(grp, 'dt group words');
      assertEquals(await deliver(id3), { status: 204, text: '' });
      assertEquals(sent.length, 2);
      const g = to(ios);
      assert(!('mutable-content' in apsOf(g)), `a group text: no mutable-content: ${JSON.stringify(g)}`);
      assert(!('apns' in to(droid)), 'group Android: no apns');
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from app_private.tag_finds where finder in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(people.map((x) => x.id))}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

Deno.test({
  name: 'alerts: the chat choice wins, Default follows the account, and aps.sound is present exactly when the sound is on',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['sender', 'iosnone', 'iosacct', 'ioschatoff', 'ioschaton', 'droidmix'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-${w}-${run}`.padEnd(16, '0'),
    }));
    const [sender, iosnone, iosacct, ioschatoff, ioschaton, droidmix] = people;
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    const ids = people.map((x) => x.id);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      for (const x of [iosnone, iosacct, ioschatoff, ioschaton]) {
        await asP(x, (tx) => tx`select public.register_device_token(${x.token}, 'ios', true)`);
      }
      await asP(droidmix, (tx) => tx`select public.register_device_token(${droidmix.token}, 'android', true)`);
      const five = [iosnone, iosacct, ioschatoff, ioschaton, droidmix];
      for (const x of five) {
        await sql`insert into app_private.tag_finds(finder, found_id) values (${sender.id}, ${x.id})`;
      }
      const grp = (await asP(sender, (tx) => tx`select public.start_group_conversation(${`edge-al-${run}`}, ${five.map((x) => x.id)}::uuid[]) as id`))[0].id as string;
      await sql`insert into public.notification_settings (user_id, alert_sound, alert_vibration) values
        (${iosacct.id}, false, false),
        (${ioschatoff.id}, true, true),
        (${ioschaton.id}, false, false),
        (${droidmix.id}, true, true)`;
      await sql`insert into public.chat_alert_settings (user_id, conversation_id, sound, vibration) values
        (${iosacct.id}, ${grp}, 'default', 'default'),
        (${ioschatoff.id}, ${grp}, 'off', 'off'),
        (${ioschaton.id}, ${grp}, 'on', 'on'),
        (${droidmix.id}, ${grp}, 'on', 'off')`;
      const [{ id: messageId }] = await asP(sender, (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
        values (${grp}, ${sender.id}, ${'alerts ' + run}) returning id`);
      assertEquals(await deliver(messageId as string), { status: 204, text: '' });
      assertEquals(sent.length, 5);
      const pushOf = (x: typeof sender) => {
        const hits = sent.filter((s) => (s.message as Record<string, unknown>).token === x.token);
        assertEquals(hits.length, 1, `${x.name}: exactly one push`);
        return hits[0].message as Record<string, unknown>;
      };
      const apsOf = (m: Record<string, unknown>) => ((m.apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps ?? {});
      const dataOf = (m: Record<string, unknown>) => (m.data ?? {}) as Record<string, unknown>;

      const mNone = pushOf(iosnone);
      assertEquals(apsOf(mNone).sound, 'default', `${iosnone.name}: sound on`);
      assertEquals(dataOf(mNone).alert_sound, '1', `${iosnone.name}: alert_sound`);
      assertEquals(dataOf(mNone).alert_vibration, '1', `${iosnone.name}: alert_vibration`);

      const mAcct = pushOf(iosacct);
      assert(!('sound' in apsOf(mAcct)), `${iosacct.name}: no sound key`);
      assertEquals(dataOf(mAcct).alert_sound, '0', `${iosacct.name}: alert_sound`);
      assertEquals(dataOf(mAcct).alert_vibration, '0', `${iosacct.name}: alert_vibration`);

      const mOff = pushOf(ioschatoff);
      assert(!('sound' in apsOf(mOff)), `${ioschatoff.name}: no sound key`);
      assertEquals(dataOf(mOff).alert_sound, '0', `${ioschatoff.name}: alert_sound`);
      assertEquals(dataOf(mOff).alert_vibration, '0', `${ioschatoff.name}: alert_vibration`);

      const mOn = pushOf(ioschaton);
      assertEquals(apsOf(mOn).sound, 'default', `${ioschaton.name}: sound on`);
      assertEquals(dataOf(mOn).alert_sound, '1', `${ioschaton.name}: alert_sound`);
      assertEquals(dataOf(mOn).alert_vibration, '1', `${ioschaton.name}: alert_vibration`);

      const mDroid = pushOf(droidmix);
      assert(!('apns' in mDroid), `${droidmix.name}: no apns key`);
      assertEquals(dataOf(mDroid).alert_sound, '1', `${droidmix.name}: alert_sound`);
      assertEquals(dataOf(mDroid).alert_vibration, '0', `${droidmix.name}: alert_vibration`);
    } finally {
      await sql.begin(async (tx) => {
        await tx`delete from public.chat_alert_settings where user_id in ${sql(ids)}`;
        await tx`delete from public.notification_settings where user_id in ${sql(ids)}`;
        await tx`delete from app_private.tag_finds where finder in ${sql(ids)}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(ids)}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

Deno.test({
  name: 'alerts: when the per-chat lookup fails, the push still goes with sound and vibration on',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const run = Date.now().toString(36);
    const who = ['sender', 'iosoff'];
    const people = who.map((w) => ({
      id: crypto.randomUUID(),
      session: crypto.randomUUID(),
      email: `${w}-${run}@edge.test`,
      name: `${w[0].toUpperCase()}${w.slice(1)}`,
      token: `edge-${w}-${run}`.padEnd(16, '0'),
    }));
    const [sender, iosoff] = people;
    const asP = <T>(x: typeof sender, body: (tx: postgres.TransactionSql) => Promise<T>) =>
      as(x.id, x.email, x.session, body);
    const ids = people.map((x) => x.id);
    try {
      for (const x of people) {
        await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
                  values (${x.id}, ${x.email}, now(), ${sql.json({ full_name: x.name })})`;
        await sql`insert into app_private.allowlist(email) values (${x.email})`;
        await sql`insert into auth.sessions (id, user_id, created_at, updated_at)
                  values (${x.session}, ${x.id}, now(), now())`;
        await asP(x, (tx) => tx`select public.activate_session()`);
      }
      await asP(iosoff, (tx) => tx`select public.register_device_token(${iosoff.token}, 'ios', true)`);
      await sql`insert into app_private.tag_finds(finder, found_id) values (${sender.id}, ${iosoff.id})`;
      const [{ id: conv }] = await asP(sender, (tx) => tx`select public.start_direct_conversation(${iosoff.id}) as id`);
      await sql`insert into public.notification_settings (user_id, alert_sound, alert_vibration)
                values (${iosoff.id}, false, false)`;
      await sql`insert into public.chat_alert_settings (user_id, conversation_id, sound, vibration)
                values (${iosoff.id}, ${conv as string}, 'off', 'off')`;
      const [{ id: messageId }] = await asP(sender, (tx) => tx`insert into public.messages(conversation_id, sender_id, body)
        values (${conv as string}, ${sender.id}, ${'alerts fail ' + run}) returning id`);
      alertsFail = true;
      let res: { status: number; text: string };
      try {
        res = await deliver(messageId as string);
      } finally {
        alertsFail = false;
      }
      assertEquals(res.status, 204);
      assertEquals(sent.length, 1);
      const m = sent[0].message as Record<string, unknown>;
      const aps = ((m.apns as { payload?: { aps?: Record<string, unknown> } } | undefined)?.payload?.aps ?? {});
      const data = (m.data ?? {}) as Record<string, unknown>;
      assertEquals(aps.sound, 'default', `${iosoff.name}: sound on after failed lookup`);
      assertEquals(data.alert_sound, '1', `${iosoff.name}: alert_sound`);
      assertEquals(data.alert_vibration, '1', `${iosoff.name}: alert_vibration`);
    } finally {
      alertsFail = false;
      await sql.begin(async (tx) => {
        await tx`delete from public.chat_alert_settings where user_id in ${sql(ids)}`;
        await tx`delete from public.notification_settings where user_id in ${sql(ids)}`;
        await tx`delete from app_private.tag_finds where finder in ${sql(ids)}`;
        await tx`delete from app_private.device_tokens where user_id in ${sql(ids)}`;
        await tx`delete from app_private.allowlist where email in ${sql(people.map((x) => x.email))}`;
      }).catch(() => {});
    }
  },
});

Deno.test({
  name: 'notify secret: ACTION_TOKEN_SECRET unset or empty -> the push is still sent, without action_token',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    const saved = Deno.env.get('ACTION_TOKEN_SECRET');
    try {
      for (const value of [undefined, '']) {
        if (value === undefined) Deno.env.delete('ACTION_TOKEN_SECRET');
        else Deno.env.set('ACTION_TOKEN_SECRET', value);
        const res = await deliver(await g.message());
        assertEquals(res.status, 204);
        assertEquals(sent.length, 1, `one push for ${JSON.stringify(value)}`);
        const data = sent[0].message.data as Record<string, unknown>;
        assert(typeof data.conversation_id === 'string', 'the push is a normal message push');
        assert(!('action_token' in data), `no action_token for ${JSON.stringify(value)}: ${JSON.stringify(data)}`);
      }
    } finally {
      if (saved === undefined) Deno.env.delete('ACTION_TOKEN_SECRET');
      else Deno.env.set('ACTION_TOKEN_SECRET', saved);
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'sent_at is when the message was written, not when the push goes out',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    try {
      const id = await g.message();
      await sql`update public.messages set created_at = now() - interval '90 seconds' where id = ${id}::uuid`;
      assertEquals((await deliver(id)).status, 204);
      assertEquals(sent.length, 1);
      const at = (sent[0].message.data as Record<string, unknown>).sent_at;
      assertEquals(at, await sentAtOf(id));
      const age = Date.now() - Number(at);
      assert(age > 85_000 && age < 110_000, `about 90 s old, got ${age} ms`);
    } finally {
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'the message row cannot be read: the push still goes, without sent_at',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const g = await groupOf(1);
    try {
      const id = await g.message();
      messageFail = true;
      try {
        assertEquals((await deliver(id)).status, 204);
      } finally {
        messageFail = false;
      }
      assertEquals(sent.length, 1);
      const data = sent[0].message.data as Record<string, unknown>;
      assertEquals(data.message_id, id);
      assert(!('sent_at' in data), JSON.stringify(data));
    } finally {
      await g.cleanup();
    }
  },
});

Deno.test({
  name: 'close the database connection',
  sanitizeOps: false,
  sanitizeResources: false,
  fn: () => sql.end(),
});
