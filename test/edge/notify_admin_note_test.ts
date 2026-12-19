// notify-on-message: the admin note branch, against the real local database
// (public.admin_note_targets claims and decides who and what) with FCM stood in for.
// Contract: design section 3 of t_bd8cf7779c; written by qa from the contract, not the function body.
// Run like notify_reaction_test.ts (local stack up, service key in SUPABASE_TEST_SERVICE_KEY).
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

type AdminOwner = { p: Person; epoch: number };

let ownersBefore: string[] | null = null; // the owners rows found before the first adminOwner(), restored at teardown

/** Makes [p] the one owner with a phone key; returns the key epoch. */
async function adminOwner(p: Person): Promise<AdminOwner> {
  if (ownersBefore === null) ownersBefore = (await sql`select user_id from app_private.owners`).map((r) => r.user_id as string);
  await sql`delete from app_private.owners`;
  await sql`insert into app_private.owners(user_id) values (${p.id})`;
  const [{ e }] = await as(p, (tx) => tx`select public.admin_view_set_phone_key(decode(repeat('11', 32), 'hex')) as e`);
  return { p, epoch: Number(e) };
}

/** Queues a note as the bridge would (a 1073-byte body) and returns its id. */
async function queueNote(epoch: number, n: number): Promise<number> {
  const [{ id }] = await sql`insert into app_private.admin_view_notes(epoch, n, kind, body)
    values (${epoch}, ${n}, 'status', decode(repeat('ab', 1073), 'hex')) returning id`;
  return Number(id);
}

const sendNote = (id: unknown) => post({ admin_note: { id } });

test('setup: nothing queued from before', async () => {
  await sql`delete from app_private.admin_view_notes`;
});
test('Android: data only, the exact keys, a constant collapse key, ttl, claimed once', async () => {
  const own = await adminOwner(await person('anote'));
  const other = await person('bystander');

  const id1 = await queueNote(own.epoch, 1);
  const r = await sendNote(id1);
  assertEquals([r.status, r.text], [204, '']);
  assertEquals(attempts.length, 1, JSON.stringify(attempts[0].raw));
  const m = attempts[0].message;

  assertEquals(m.token, own.p.token, 'only the owner device');
  assert(!('notification' in m), 'no notification block');
  assertEquals(Object.keys(m).sort(), ['android', 'data', 'token']);

  const d = data(attempts[0]);
  assertEquals(Object.keys(d).sort(), ['ct', 'e', 'kind', 'n', 'user_id']);
  assertEquals(d.kind, 'admin');
  assertEquals(d.user_id, own.p.id);
  assertEquals(d.e, String(own.epoch));
  assertEquals(d.n, '1');
  const ct = d.ct;
  assert(ct.length >= 1400 && ct.length <= 1500, 'ct is the base64 of the 1073-byte body');
  assert(!/[\r\n]/.test(ct));

  const android = m.android as Record<string, string>;
  assertEquals(android.priority, 'high');
  assert(typeof android.collapse_key === 'string' && android.collapse_key.length > 0);
  assertEquals(android.ttl, '21600s');
  const key = android.collapse_key;

  cleanLogs(r.lines, [ct.slice(0, 40), own.p.token, other.token]);

  // claimed once
  const again = await sendNote(id1);
  assertEquals([again.status, again.text, attempts.length], [204, '', 0]);

  // constant collapse key
  const id2 = await queueNote(own.epoch, 2);
  await sendNote(id2);
  assertEquals(
    (attempts[0].message.android as Record<string, string>).collapse_key,
    key,
    'the same collapse key for every note'
  );
});
test('bad or unknown ids: 204, empty, nothing sent; the good twin sends', async () => {
  const own = await adminOwner(await person('badids'));

  rpcCalls.length = 0;
  const bad: unknown[] = [
    'abc',
    '12',
    -1,
    0,
    1.5,
    1e30,
    9007199254740993,
    '9999999999999999999999',
    null,
    undefined,
    [1],
    { id: 1 },
    true,
    '',
  ];

  for (const b of bad) {
    const r = await sendNote(b);
    assertEquals(
      [r.status, r.text, attempts.length],
      [204, '', 0],
      'nothing for ' + JSON.stringify(b)
    );
    cleanLogs(r.lines, []);
  }

  // malformed bodies via post()
  const malformedBodies = [
    { admin_note: null },
    { admin_note: 'x' },
    { admin_note: {} },
    { admin_note: [] },
    'not json',
  ];

  for (const body of malformedBodies) {
    const r = await post(body);
    assertEquals(
      [r.status, r.text, attempts.length],
      [204, '', 0],
      'malformed body: ' + JSON.stringify(body)
    );
    cleanLogs(r.lines, []);
  }

  assertEquals(rpcCalls.length, 0, 'a bad id never reaches the database');

  // unknown id
  const unknown = await sendNote(987654321);
  assertEquals(
    [unknown.status, unknown.text, attempts.length],
    [204, '', 0],
    'unknown id'
  );

  // good twin
  const id = await queueNote(own.epoch, 1);
  const ok = await sendNote(id);
  assertEquals(
    [ok.status, ok.text, attempts.length],
    [204, '', 1],
    'good twin'
  );
});
test('iPhone: a generic alert, no ct, no mutable-content, nothing private', async () => {
  const own = await adminOwner(await person('ios-note', { platform: 'ios' }));
  const id = await queueNote(own.epoch, 1);
  const r = await sendNote(id);
  assertEquals([r.status, r.text, attempts.length], [204, '', 1]);

  const m = attempts[0].message as Record<string, any>;
  assertEquals(m.token, own.p.token);
  assert(
    m.notification &&
      typeof m.notification.title === 'string' &&
      m.notification.title.length > 0 &&
      typeof m.notification.body === 'string' &&
      m.notification.body.length > 0,
    'a generic alert',
  );
  assert(!('ct' in data(attempts[0])), 'no ct on iPhone');
  assert(!attempts[0].raw.includes('abababab'), 'no body bytes');

  const aps = m.apns?.payload?.aps ?? {};
  assert(!('mutable-content' in aps), 'no mutable-content');
  assert(!('badge' in aps));

  cleanLogs(r.lines, [own.p.token]);
});

test('iPhone: the words are SIS and New message', async () => {
  const own = await adminOwner(await person('ios-words', { platform: 'ios' }));
  const r = await sendNote(await queueNote(own.epoch, 1));
  assertEquals(r.status, 204);
  const m = attempts[0].message as Record<string, any>;
  assertEquals([m.notification.title, m.notification.body], ['SIS', 'New message']);
});

test('a failing targets call logs its error code, not its message', async () => {
  const own = await adminOwner(await person('rpc-fail'));
  const id = await queueNote(own.epoch, 1);
  targetsFail = { status: 500, body: { code: 'XX000', message: 'LEAKY-DETAIL-7f3a', details: null, hint: null } };
  try {
    const r = await sendNote(id);
    assertEquals([r.status, attempts.length], [204, 0]);
    const all = r.lines.join('\n');
    assert(all.includes('XX000'), 'the error code is logged: ' + all);
    assert(!all.includes('LEAKY-DETAIL-7f3a'), 'the message is not logged');
  } finally {
    targetsFail = null;
  }
});

test('FCM 401: one retry; FCM 500: no resend', async () => {
  const own = await adminOwner(await person('retry-note'));
  answers.push({
    status: 401,
    body: { error: { code: 401, status: 'UNAUTHENTICATED' } },
  });

  const r = await sendNote(await queueNote(own.epoch, 1));
  assertEquals(attempts.length, 2, 'the refused send and one retry');
  assertEquals(attempts[1].raw, attempts[0].raw, 'the same push again');

  answers.push({
    status: 500,
    body: { error: { code: 500, status: 'INTERNAL' } },
  });

  const id2 = await queueNote(own.epoch, 2);
  const r2 = await sendNote(id2);
  assertEquals([r2.status, r2.text, attempts.length], [204, '', 1], 'one try, no resend');

  const again = await sendNote(id2);
  assertEquals(attempts.length, 0, 'claimed: not sent again');

  answers.length = 0;
  cleanLogs(r2.lines, [own.p.token]);
});

test('teardown: leave the database as found', async () => {
  await sql`delete from app_private.admin_view_notes`;
  await sql`delete from app_private.admin_view_keys`;
  await sql`delete from app_private.owners`;
  for (const id of ownersBefore ?? []) await sql`insert into app_private.owners(user_id) values (${id})`;
  await sql.end();
});
