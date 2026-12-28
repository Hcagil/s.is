// notify-on-message: the panel note branch, against the real local database with FCM stood in for. Written by qa from the contract.
import postgres from 'npm:postgres@3.4.5';
import { assert, assertEquals } from 'jsr:@std/assert@1';

const apiUrl = Deno.env.get('SUPABASE_TEST_URL') ?? 'http://host.docker.internal:54321';
const dbUrl = Deno.env.get('SUPABASE_TEST_DB_URL') ??
  'postgresql://postgres:postgres@host.docker.internal:54322/postgres';
const serviceKey = Deno.env.get('SUPABASE_TEST_SERVICE_KEY') ?? '';
if (!serviceKey) throw new Error('SUPABASE_TEST_SERVICE_KEY is not set (the stack\'s SECRET_KEY)');

const pair = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true,
  ['sign', 'verify'],
);
const der = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
Deno.env.set('FCM_SERVICE_ACCOUNT', JSON.stringify({
  client_email: 'sender@sis-test.iam.gserviceaccount.com',
  private_key: btoa(String.fromCharCode(...der)), // a throwaway key made per run
  project_id: 'sis-test',
}));
Deno.env.set('SUPABASE_URL', apiUrl);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', serviceKey);

// ---- the fake Google ------------------------------------------------------
type Attempt = { auth: string; raw: string; message: Record<string, unknown> };
const attempts: Attempt[] = [];
const rpcCalls: string[] = []; // every claim call the function made to the database
const answers: { status: number; body: unknown }[] = []; // next FCM answers, in order; empty = 200
let targetsFail: { status: number; body: unknown } | null = null; // when set, the targets RPC answers this
let mints = 0;
const realFetch = globalThis.fetch;
globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  if (url.startsWith('https://oauth2.googleapis.com/')) {
    mints++;
    return Response.json({ access_token: `ya29.rx-fake-${mints}`, token_type: 'Bearer', expires_in: 3600 });
  }
  if (url.startsWith('https://fcm.googleapis.com/')) {
    const auth = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined)).get('authorization') ?? '';
    const raw = String(init?.body ?? await (input as Request).text());
    attempts.push({ auth, raw, message: JSON.parse(raw).message });
    const a = answers.shift();
    if (a) return Response.json(a.body, { status: a.status });
    return Response.json({ name: `projects/sis-test/messages/${attempts.length}` });
  }
  if (url.includes('/rpc/admin_note_targets')) rpcCalls.push(url);
  if (url.includes('/rpc/admin_note_targets') && targetsFail) return Response.json(targetsFail.body, { status: targetsFail.status });
  return realFetch(input, init);
};

// ---- the runtime the function is deployed into -----------------------------
let handler: ((req: Request) => Response | Promise<Response>) | undefined;
const pending: Promise<unknown>[] = [];
(globalThis as Record<string, unknown>).EdgeRuntime = { waitUntil: (p: Promise<unknown>) => pending.push(p) };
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

/** Posts [body] (a string as is, anything else as JSON); every console line written meanwhile is captured. */
async function post(body: unknown) {
  attempts.length = 0;
  pending.length = 0;
  const lines: string[] = [];
  const kinds = ['log', 'info', 'warn', 'error', 'debug', 'trace'] as const;
  const saved = kinds.map((k) => console[k]);
  for (const k of kinds) {
    console[k] = (...args: unknown[]) => {
      lines.push(args.map((a) => {
        if (typeof a === 'string') return a;
        if (a instanceof Error) return `${a.message} ${a.stack}`;
        try { return JSON.stringify(a); } catch { return String(a); }
      }).join(' '));
    };
  }
  try {
    const res = await handler!(new Request('http://localhost/notify-on-message', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    }));
    const text = await res.text();
    await Promise.allSettled([...pending]);
    return { status: res.status, text, lines };
  } finally {
    kinds.forEach((k, i) => (console[k] = saved[i]));
  }
}
const UUID_ANY = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
/** The logs name no id and none of [secrets]. */
function cleanLogs(lines: string[], secrets: string[]) {
  for (const l of lines) {
    assert(!UUID_ANY.test(l), `a log line carries an id: ${l}`);
    for (const s of secrets) assert(!l.includes(s), `a log line carries "${s}": ${l}`);
  }
}
const b64 = async (alg: string, s: string) =>
  btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest(alg, new TextEncoder().encode(s)))))
    .replace(/=+$/, '');
type Person = { id: string; session: string; email: string; name: string; token: string };
const run = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;

function as<T>(p: Person, body: (tx: postgres.TransactionSql) => Promise<T>) {
  return sql.begin(async (tx) => {
    await tx`select set_config('request.jwt.claims', ${JSON.stringify({
      sub: p.id, role: 'authenticated', email: p.email, session_id: p.session,
    })}, true)`;
    await tx`set local role authenticated`;
    return await body(tx);
  });
}

/** A signed-in, allowlisted, keyed person whose one device draws admin notes. */
async function person(tag: string, opts: { platform?: 'android' | 'ios'; preview?: 'full' | 'sender' | 'none' } = {}) {
  const p: Person = {
    id: crypto.randomUUID(),
    session: crypto.randomUUID(),
    email: `rx-${tag}-${run}@mail.test`,
    name: `Rx ${tag}`,
    token: `rx-tok-${crypto.randomUUID()}`,
  };
  await sql`insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
            values (${p.id}, ${p.email}, now(), ${sql.json({ full_name: p.name })})`;
  await sql`insert into app_private.allowlist(email) values (${p.email})`;
  await sql`insert into auth.sessions (id, user_id, created_at, updated_at) values (${p.session}, ${p.id}, now(), now())`;
  await as(p, (tx) => tx`select public.activate_session()`);
  const keys = await Promise.all(['I', 'S', '1', 'F'].map((k) => b64('SHA-256', `${p.email}${k}`)));
  const sig = await b64('SHA-512', p.email);
  await as(p, (tx) => tx`select public.publish_olm_keys(${keys[0]}, ${keys[1]}, ${sig}, ${[keys[2]]}::text[], ${keys[3]})`);
  await as(p, (tx) => tx`select public.register_device_token(${p.token}, ${opts.platform ?? 'android'}, true, true)`);
  if (opts.preview) await as(p, (tx) => tx`insert into public.notification_settings(preview) values (${opts.preview!})`);
  return p;
}
const data = (a: Attempt) => a.message.data as Record<string, string>;
const test = (name: string, fn: () => Promise<void>) =>
  Deno.test({ name, sanitizeOps: false, sanitizeResources: false, fn });


async function panelPair(tag: string, platform: 'android' | 'ios' = 'android') {
  const p = await person(tag, { platform });
  const c = await person(tag + 'c');
  await sql`insert into app_private.panel_people(bridge_uid, person_uid) values (${c.id}, ${p.id})`;
  await sql`insert into app_private.person_rights(user_id, right_name) values (${p.id}, 'panel')`;
  await as(p, (tx) => tx`select public.panel_set_phone_key(decode(repeat('11', 32), 'hex'))`);
  await as(c, (tx) => tx`select public.panel_bridge_set_key(decode(repeat('22', 32), 'hex'))`);
  return { p, c };
}

async function notify(c) {
  const [{ ok }] = await as(c, (tx) => tx`select public.panel_bridge_notify() as ok`);
  return ok as boolean;
}

async function noteId(p) {
  const [{ id }] = await sql`select max(id) as id from app_private.panel_notes where person_uid = ${p.id}`;
  return Number(id);
}

const sendPanel = (id: number) => post({ panel_note: { id } });

test('English: one push with the fixed words', async () => {
  const { p, c } = await panelPair('en');
  await sql`update public.profiles set app_language = 'en' where user_id = ${p.id}`;
  assert(await notify(c));
  const r = await sendPanel(await noteId(p));
  assertEquals(attempts.length, 1);
  const m = attempts[0].message;
  assertEquals(m.token, p.token);
  const s = JSON.stringify(m);
  assert(s.includes('"SIS"'));
  assert(s.includes('Something new is waiting for you'));
  assertEquals(data(attempts[0]).kind, 'panel');
  assertEquals(data(attempts[0]).user_id, p.id);
  assert(s.includes('21600'));
});

test('Turkish when no language is chosen', async () => {
  const { p, c } = await panelPair('tr');
  assert(await notify(c));
  const r = await sendPanel(await noteId(p));
  assertEquals(attempts.length, 1);
  const s = JSON.stringify(attempts[0].message);
  assert(s.includes('Sizi bekleyen yeni bir şey var'));
});

test('right gone after queueing: nothing is sent', async () => {
  const { p, c } = await panelPair('rightgone');
  assert(await notify(c));
  const id = await noteId(p);
  await sql`delete from app_private.person_rights where user_id = ${p.id}`;
  await sendPanel(id);
  assertEquals(attempts.length, 0);
});

test('invite gone: nothing is sent', async () => {
  const { p, c } = await panelPair('invitegone');
  assert(await notify(c));
  const id = await noteId(p);
  await sql`delete from app_private.allowlist where email = ${p.email}`;
  await sendPanel(id);
  assertEquals(attempts.length, 0);
});

test('session gone: nothing is sent', async () => {
  const { p, c } = await panelPair('sessiongone');
  assert(await notify(c));
  const id = await noteId(p);
  await sql`delete from auth.sessions where id = ${p.session}`;
  await sendPanel(id);
  assertEquals(attempts.length, 0);
});

test('a second claim sends nothing', async () => {
  const { p, c } = await panelPair('secondclaim');
  assert(await notify(c));
  const id = await noteId(p);
  await sendPanel(id);
  assertEquals(attempts.length, 1);
  attempts.length = 0;
  await sendPanel(id);
  assertEquals(attempts.length, 0);
});

test('inside 10 minutes a second notify is refused', async () => {
  const { p, c } = await panelPair('notifyrefuse');
  assert(await notify(c));
  const first = await noteId(p);
  assertEquals(await notify(c), false);
  assertEquals(await noteId(p), first);
});

test('a later note replaces the earlier one', async () => {
  const { p, c } = await panelPair('replace');
  assert(await notify(c));
  const firstId = await noteId(p);
  await sendPanel(firstId);
  const firstKey = (attempts[0].message.android as Record<string, string>).collapse_key;
  assert(typeof firstKey === 'string' && firstKey.length > 0);
  await sql`delete from app_private.panel_calls where person_uid = ${p.id}`;
  assert(await notify(c));
  const secondId = await noteId(p);
  await sendPanel(secondId);
  const secondKey = (attempts[0].message.android as Record<string, string>).collapse_key;
  assertEquals(firstKey, secondKey);
});

for (const [lang, words] of [['en','Something new is waiting for you'],['tr','Sizi bekleyen yeni bir şey var']] as const) {
  test(`iPhone ${lang}: the fixed words, nothing of the content, one collapse key`, async () => {
    const { p, c } = await panelPair('ios' + lang, 'ios');
    await sql`update public.profiles set app_language = ${lang} where user_id = ${p.id}`;
    assert(await notify(c));
    const r = await sendPanel(await noteId(p));

    assertEquals(attempts.length, 1);
    const m = attempts[0].message as Record<string, any>;
    assertEquals(m.token, p.token);
    assertEquals([m.notification.title, m.notification.body], ['SIS', words]);

    const d = data(attempts[0]);
    assertEquals(d.kind, 'panel');
    assertEquals(d.user_id, p.id);

    const aps = m.apns?.payload?.aps ?? {};
    assert(!('mutable-content' in aps));
    assert(!('badge' in aps));

    const collapseId = m.apns?.headers?.['apns-collapse-id'];
    assert(typeof collapseId === 'string');
    assert(collapseId.length > 0);

    assert(!attempts[0].raw.includes(p.name));
    assert(!attempts[0].raw.includes(p.email));
    assert(!attempts[0].raw.includes(c.id));
    assert(!attempts[0].raw.includes(c.name));

    cleanLogs(r.lines, [p.token]);
  });
}

async function cut(stmt: (tx: postgres.TransactionSql) => Promise<unknown>) {
  await sql.begin(async (tx) => {
    await tx`set local session_replication_role = replica`;
    await stmt(tx);
  });
}

async function standing(p: { id: number; token: string; email: string; session: string }) {
  const [{ note, token, right, invite, session }] = await sql`
    select
      exists(select 1 from app_private.panel_notes where person_uid = ${p.id}) as note,
      exists(select 1 from app_private.device_tokens where token = ${p.token}) as token,
      exists(select 1 from app_private.person_rights where user_id = ${p.id} and right_name = 'panel') as "right",
      exists(select 1 from app_private.allowlist where email = ${p.email}) as invite,
      exists(select 1 from auth.sessions where id = ${p.session}) as "session"
  `;
  return { note, token, right, invite, session };
}

const removalCases: [string, (tx: postgres.TransactionSql, p: any) => Promise<void>][] = [
  ['right', async (tx, p) => {
    await tx`delete from app_private.person_rights where user_id = ${p.id}`;
  }],
  ['invite', async (tx, p) => {
    await tx`delete from app_private.allowlist where email = ${p.email}`;
  }],
  ['session', async (tx, p) => {
    await tx`delete from auth.sessions where id = ${p.session}`;
  }],
];

for (const [reason, removal] of removalCases) {
  test(`only the ${reason} gone: nothing is sent`, async () => {
    const { p, c } = await panelPair(`only${reason}`);
    assert(await notify(c));
    const id = await noteId(p);
    await cut((tx) => removal(tx, p));
    assertEquals(await standing(p), {
      note: true,
      token: true,
      right: reason !== 'right',
      invite: reason !== 'invite',
      session: reason !== 'session',
    });
    await sendPanel(id);
    assertEquals(attempts.length, 0);
  });
}

for (const [age, sent] of [[110, 1], [130, 0] as const]) {
  test(`a note ${age} seconds old: ${sent} push`, async () => {
    const { p, c } = await panelPair(`age${age}`);
    assert(await notify(c));
    const id = await noteId(p);
    await sql`update app_private.panel_notes set created_at = now() - make_interval(secs => ${age}) where id = ${id}`;
    await sendPanel(id);
    assertEquals(attempts.length, sent);
  });
}

test('iPhone: the next note has the same collapse id', async () => {
  const { p, c } = await panelPair('iossame', 'ios');
  assert(await notify(c));
  await sendPanel(await noteId(p));
  const idOf = () => (attempts[0].message as Record<string, any>).apns.headers['apns-collapse-id'] as string;
  const first = idOf();
  await sql`delete from app_private.panel_calls where person_uid = ${p.id}`;
  assert(await notify(c));
  await sendPanel(await noteId(p));
  assertEquals(attempts.length, 1);
  assertEquals(idOf(), first);
});

test('a new note only after 10 minutes', async () => {
  const { p, c } = await panelPair('gap');
  assert(await notify(c));
  await sql`update app_private.panel_calls set called_at = now() - interval '590 seconds' where person_uid = ${p.id}`;
  assertEquals(await notify(c), false);
  await sql`update app_private.panel_calls set called_at = now() - interval '610 seconds' where person_uid = ${p.id}`;
  assertEquals(await notify(c), true);
});

test('teardown', async () => {
  await sql`delete from app_private.allowlist where email like ${'rx-%-' + run + '@mail.test'};`
  await sql`delete from auth.users where email like ${'rx-%-' + run + '@mail.test'};`
  await sql.end();
});
