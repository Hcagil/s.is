import postgres from 'npm:postgres@3.4.5';
import { assert, assertEquals } from 'jsr:@std/assert@1';
const apiUrl = Deno.env.get('SUPABASE_TEST_URL') ?? 'http://host.docker.internal:54321';
const dbUrl = Deno.env.get('SUPABASE_TEST_DB_URL') ?? 'postgresql://postgres:postgres@host.docker.internal:54322/postgres';
const serviceKey = Deno.env.get('SUPABASE_TEST_SERVICE_KEY') ?? '';
if (!serviceKey) throw new Error('SUPABASE_TEST_SERVICE_KEY is not set');
// the local stack's public default, the same one test/support uses
const anonToken = Deno.env.get('SUPABASE_TEST_ANON_KEY') ?? 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH';
const sql = postgres(dbUrl, { max: 1, onnotice: () => {} });
const run = `${Date.now().toString(36)}`;
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, sanitizeOps: false, sanitizeResources: false, fn });
const pass = 'qa-' + crypto.randomUUID();
type P = { id: string; token: string };
async function call(path: string, token: string | null, body?: unknown, method = 'POST', type = 'application/json') {
  const headers: Record<string, string> = { apikey: anonToken, 'content-type': type };
  headers.authorization = `Bearer ${token ?? anonToken}`;
  const res = await fetch(apiUrl + path, { method, headers, body: body === undefined ? undefined : type === 'application/json' ? JSON.stringify(body) : body as BodyInit });
  const text = await res.text();
  return { status: res.status, text };
}
async function person(tag: string): Promise<P> {
  const email = `pl-${tag}-${run}@mail.test`;
  await sql`insert into app_private.allowlist(email) values (${email})`;
  const made = await fetch(apiUrl + '/auth/v1/admin/users', { method: 'POST', headers: { apikey: serviceKey, authorization: `Bearer ${serviceKey}`, 'content-type': 'application/json' }, body: JSON.stringify({ email, password: pass, email_confirm: true }) });
  const { id } = await made.json();
  const signed = await fetch(apiUrl + '/auth/v1/token?grant_type=password', { method: 'POST', headers: { apikey: anonToken, 'content-type': 'application/json' }, body: JSON.stringify({ email, password: pass }) });
  const { access_token } = await signed.json();
  assert(id && access_token, `sign in failed for ${tag}`);
  const p = { id, token: access_token };
  await call('/rest/v1/rpc/activate_session', p.token, {});
  return p;
}
const rpc = (p: P | null, fn: string, args: unknown = {}) => call(`/rest/v1/rpc/${fn}`, p?.token ?? null, args);
const upload = (p: P | null, bucket: string, path: string) => call(`/storage/v1/object/${bucket}/${path}`, p?.token ?? null, new Uint8Array([1, 2, 3]), 'POST', 'application/octet-stream');
const download = (p: P | null, bucket: string, path: string) => call(`/storage/v1/object/authenticated/${bucket}/${path}`, p?.token ?? null, undefined, 'GET');
const list = (p: P | null, bucket: string, folder: string) => call(`/storage/v1/object/list/${bucket}`, p?.token ?? null, { prefix: folder });
const hex32 = () => crypto.randomUUID().replaceAll('-', '');
const key = (byte: string) => '\\x' + byte.repeat(32);

let a: P, ac: P, b: P, bc: P, none: P, gone: P, gc: P;
let file: string, pic: string, goneFile: string;

test('setup', async () => {
  a = await person('a');
  ac = await person('ac');
  b = await person('b');
  bc = await person('bc');
  none = await person('none');
  gone = await person('gone');
  gc = await person('gc');
  await sql`insert into app_private.panel_people(bridge_uid, person_uid) values (${ac.id}, ${a.id}), (${bc.id}, ${b.id}), (${gc.id}, ${gone.id})`;
  await sql`insert into app_private.person_rights(user_id, right_name) values (${a.id}, 'panel'), (${b.id}, 'panel'), (${gone.id}, 'panel')`;
  for (const [p, comp] of [[a, ac], [b, bc], [gone, gc]]) {
    const r1 = await rpc(p, 'panel_set_phone_key', { p_pub: key('11') });
    assertEquals(r1.status, 200, `${p.id} panel_set_phone_key`);
    const r2 = await rpc(comp, 'panel_bridge_set_key', { p_pub: key('22') });
    assertEquals(r2.status, 200, `${comp.id} panel_bridge_set_key`);
  }
  file = `${a.id}/${hex32()}`;
  pic = `${a.id}/${hex32()}`;
  const r3 = await upload(ac, 'panel-files', file);
  assertEquals(r3.status, 200, 'ac upload file');
  const r4 = await upload(a, 'panel-pictures', pic);
  assertEquals(r4.status, 200, 'a upload pic');
  goneFile = `${gone.id}/${hex32()}`;
  const r5 = await upload(gc, 'panel-files', goneFile);
  assertEquals(r5.status, 200, 'gc upload goneFile');
  await sql`delete from app_private.person_rights where user_id = ${gone.id}`;
});

test('controls: the person and its computer get through', async () => {
  const r1 = await download(a, 'panel-files', file);
  assertEquals(r1.status, 200, 'a download file');
  const r2 = await download(ac, 'panel-pictures', pic);
  assertEquals(r2.status, 200, 'ac download pic');
  const r3 = await rpc(a, 'panel_state');
  assertEquals(r3.status, 200, 'a panel_state');
  assert(r3.text !== '[]', 'panel_state not empty');
  const r4 = await list(a, 'panel-files', a.id);
  assert(r4.text.includes(file.split('/')[1]), 'list includes file');
});

test('anonymous, no right, removed, second person and their computer are refused', async () => {
  const cases: [string, P | null][] = [
    ['anon', null],
    ['none', none],
    ['gone', gone],
    ['gc', gc],
    ['b', b],
    ['bc', bc],
  ];
  for (const [name, who] of cases) {
    const d1 = await download(who, 'panel-files', file);
    assert(d1.status >= 400, `${name} download file`);
    const d2 = await download(who, 'panel-pictures', pic);
    assert(d2.status >= 400, `${name} download pic`);
    const u1 = await upload(who, 'panel-files', `${a.id}/${hex32()}`);
    assert(u1.status >= 400, `${name} upload file`);
    const u2 = await upload(who, 'panel-pictures', `${a.id}/${hex32()}`);
    assert(u2.status >= 400, `${name} upload pic`);
    const l = await list(who, 'panel-files', a.id);
    assert(!l.text.includes(file.split('/')[1]), `${name} list does not include file`);
  }
});

test('no right: every panel function is refused over the API', async () => {
  const nos: (P | null)[] = [null, none, gone, gc];
  for (const who of nos) {
    const funcs: [string, unknown][] = [
      ['panel_set_phone_key', { p_pub: key('33') }],
      ['panel_fetch', { p_after_id: 0 }],
      ['panel_got', { p_ids: [1] }],
      ['panel_bridge_state', {}],
      ['panel_bridge_take', { p_after_id: 0 }],
      ['panel_bridge_notify', {}],
    ];
    for (const [fn, args] of funcs) {
      const r = await rpc(who, fn, args);
      assert(r.status >= 400, `${who?.id ?? 'null'} ${fn} refused`);
    }
    const r2 = await rpc(who, 'panel_state');
    if (r2.status >= 400) {
      assert(r2.status >= 400, `${who?.id ?? 'null'} panel_state refused`);
    } else {
      assert(r2.text === '[]', `${who?.id ?? 'null'} panel_state empty`);
    }
  }
});

test('a removed person cannot reach its own old file', async () => {
  const r1 = await download(gone, 'panel-files', goneFile);
  assert(r1.status >= 400, 'gone download own file');
  const r2 = await download(gc, 'panel-files', goneFile);
  assert(r2.status >= 400, 'gc download goneFile');
});

test('no overwrite, and the owner side cannot be reached', async () => {
  const r1 = await upload(ac, 'panel-files', file);
  assert(r1.status >= 400, 'ac overwrite file');
  for (const who of [a, ac]) {
    const r2 = await upload(who, 'admin-files', `${who.id}/${hex32()}`);
    assert(r2.status >= 400, `${who.id} admin upload`);
    const r3 = await rpc(who, 'admin_view_set_phone_key', { p_pub: key('44') });
    assert(r3.status >= 400, `${who.id} admin_view_set_phone_key`);
  }
});

test('no right: not even into the own folder', async () => {
  for (const who of [none, gone]) {
    assert((await upload(who, 'panel-files', who.id + '/' + hex32())).status >= 400, 'own panel-files');
    assert((await upload(who, 'panel-pictures', who.id + '/' + hex32())).status >= 400, 'own panel-pictures');
  }
});

test('only the own side deletes a file', async () => {
  const del = (who: P) => call('/storage/v1/object/panel-files', who.token, { prefixes: [file] }, 'DELETE');
  for (const who of [b, bc, none]) await del(who);
  assertEquals((await download(a, 'panel-files', file)).status, 200, 'others cannot delete it');
  assertEquals((await del(a)).status, 200, 'the phone deletes after receipt');
  assert((await download(a, 'panel-files', file)).status >= 400, 'the file is gone');
  await sql`delete from app_private.storage_removal_queue where bucket like 'panel-%'`;
});

test('teardown', async () => {
  await sql`delete from app_private.allowlist where email like ${'pl-%-' + run + '@mail.test'}`;
  await sql`delete from auth.users where email like ${'pl-%-' + run + '@mail.test'}`;
  await sql.end();
});
