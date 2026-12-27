// sales total reader against a fake source on 127.0.0.1
// the list page holds the shop list
// each shop's amount is JSON
// Run: deno test
import { assert, assertEquals } from 'jsr:@std/assert@1';
import { fetchSalesTotal, SalesError } from '../../supabase/functions/sales-total/source.ts';

const password = 'qa-source-pw-' + crypto.randomUUID();
const cookieVal = 'qa-cookie-' + crypto.randomUUID();

const logged: string[] = [];
for (const k of ['log', 'info', 'warn', 'error', 'debug'] as const) {
  const real = console[k];
  console[k] = (...a: unknown[]) => {
    logged.push(a.map(String).join(' '));
    real(...a);
  };
}

type Hit = { method: string; path: string; search: string; cookie: string | null; ctype: string | null; body: string };
type Reply = (req: Request, hit: Hit) => Response | Promise<Response>;
const hits: Hit[] = [];
let onLogin: Reply = (r, h) => defaultLogin(r, h);
let onList: Reply = (r, h) => defaultList(r, h);
let onShop: Reply = (r, h) => defaultShop(r, h);
const issued: { cookie: string; field: string }[] = [];
let rejectedLogins = 0;
const defaultLoginPage: Reply = () => {
  const cookie = crypto.randomUUID();
  const field = crypto.randomUUID();
  issued.push({ cookie, field });
  const headers = new Headers();
  headers.append('set-cookie', `VBRS=visit-${cookie}; path=/`);
  headers.append('set-cookie', `__RequestVerificationToken=${cookie}; path=/; HttpOnly`);
  const html = `<html><form><input name="__RequestVerificationToken" type="hidden" value="${field}" /></form></html>`;
  return new Response(html, { headers });
};

let onLoginPage: Reply = defaultLoginPage;
const defaultLogin: Reply = (_req, hit) => {
  const form = new URLSearchParams(hit.body);
  const ok = issued.some((t) =>
    (hit.cookie ?? '').includes(`__RequestVerificationToken=${t.cookie}`) &&
    form.get('__RequestVerificationToken') === t.field
  );
  if (!ok) {
    rejectedLogins++;
    return new Response('error', { status: 500 });
  }
  if (form.get('Password') === password) return new Response(null, { status: 302, headers: loginCookies() });
  return new Response(null, { status: 302, headers: { location: '/Authentication/Login' } });
};
const server = Deno.serve({ hostname: '127.0.0.1', port: 0, onListen: () => {} }, async (req) => {
  const u = new URL(req.url);
  const hit: Hit = {
    method: req.method,
    path: u.pathname,
    search: u.search,
    cookie: req.headers.get('cookie'),
    ctype: req.headers.get('content-type'),
    body: await req.text(),
  };
  hits.push(hit);
  if (u.pathname === '/Authentication/Login') return onLoginPage(req, hit);
  if (u.pathname === '/Authentication/LoginAction') return onLogin(req, hit);
  if (u.pathname === '/OzetRaporlar/List') return onList(req, hit);
  if (u.pathname === '/BranchReportData/SummaryBranch') return onShop(req, hit);
  return new Response('not found', { status: 404 });
});
const base = `http://127.0.0.1:${server.addr.port}`;

function loginCookies(): Headers {
  const headers = new Headers({ location: '/' });
  headers.append('set-cookie', `ASP.NET_SessionId=${cookieVal}; path=/; HttpOnly; SameSite=Lax`);
  headers.append('set-cookie', `PRSIG=sig-qa; path=/; HttpOnly`);
  headers.append('set-cookie', `PRAUT=aut-qa; expires=Thu, 04-Mar-2027 10:00:00 GMT; path=/`);
  headers.append('set-cookie', `VGMSTRS=g-qa; Expires=Fri, 05 Mar 2027 10:00:00 GMT; path=/`);
  headers.append('set-cookie', `ATYPE=1; path=/; secure`);
  headers.append('set-cookie', `PRTYPE=2; path=/`);
  return headers;
}

let shops: { id: string; name: string }[] = [];
let amounts: Record<string, number> = {};

function page(list: unknown = shops, pad = ''): string {
  return `<html><body>${pad}<a class="tarihLink dash-stat-value" data-summary-total="ciro">…</a><script>var x = { branches: ${
    JSON.stringify(list)
  }, other: 1 };</script></body></html>`;
}

const defaultList: Reply = (_req, hit) => {
  if ((hit.cookie ?? '').includes('PRAUT=aut-qa')) return new Response(page(shops, 'p'.repeat(33000)));
  return new Response(null, { status: 302, headers: { location: '/Authentication/Login' } });
};

const defaultShop: Reply = (_req, hit) => {
  if (!(hit.cookie ?? '').includes('PRAUT=aut-qa')) {
    return new Response(null, { status: 302, headers: { location: '/Authentication/Login' } });
  }
  const id = new URLSearchParams(hit.search).get('branchId') ?? '';
  return shopReply(id, amounts[id]);
};

function shopReply(id: string, ciro: unknown, extra: Record<string, unknown> = {}): Response {
  const body = {
    id,
    name: 'Test Shop',
    ok: true,
    error: null,
    ciro,
    adisyon: 3,
    indirim: 0,
    chartRows: null,
    ...extra,
  };
  return new Response(JSON.stringify(body), {
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

function setup(
  over: Partial<Record<'SALES_SOURCE_URL' | 'SALES_SOURCE_USER' | 'SALES_SOURCE_PASSWORD', string | null>> = {},
) {
  const env = { SALES_SOURCE_URL: base + '/', SALES_SOURCE_USER: 'qa-user', SALES_SOURCE_PASSWORD: password, ...over };
  for (const [k, v] of Object.entries(env)) v === null ? Deno.env.delete(k) : Deno.env.set(k, v);
  hits.length = 0;
  logged.length = 0;
  issued.length = 0;
  rejectedLogins = 0;
  onLoginPage = defaultLoginPage;
  onLogin = defaultLogin;
  onList = defaultList;
  onShop = defaultShop;
  shops = [{ id: '25', name: 'Test Shop A' }];
  amounts = { '25': 1234.56 };
}

// Every failure: the right kind, and nothing secret in the error or the log.
async function fails(code: SalesErrorCode | 'plain', prev = false): Promise<unknown> {
  let err: unknown;
  try {
    const v = await fetchSalesTotal('2026-03-04', prev);
    throw new Error(`expected ${code}, got the value ${JSON.stringify(v)}`);
  } catch (e) {
    err = e;
  }
  if (code === 'plain') {
    assert(!(err instanceof SalesError), `expected a plain Error, got SalesError(${(err as SalesError).code})`);
  } else {
    assert(err instanceof SalesError, `expected SalesError(${code}), got ${err}`);
    assertEquals(err.code, code);
  }
  const text = `${String(err)} ${(err as Error).message} ${(err as Error).stack} ${JSON.stringify(err)} ${
    logged.join(' ')
  }`;
  for (const s of [password, cookieVal, 'Test Shop', '1234.56', '1.234,56', '<html', 'qa-user']) {
    assert(!text.includes(s), `the error or the log holds ${s}: ${text}`);
  }
  return err;
}
type SalesErrorCode = 'login' | 'timeout' | 'shape' | 'config' | 'other';

async function failsAt(code, step: string, prev = false) {
  const e = await fails(code, prev) as SalesError;
  assertEquals(e.step, step);
}

const opts = { sanitizeOps: false, sanitizeResources: false };

Deno.test({
  ...opts,
  name: 'today: logs in with the form, reads the list and the shop with durum=bugun',
  fn: async () => {
    setup();
    assertEquals(await fetchSalesTotal('2026-03-04', false), '1.234,56');
    assertEquals(
      hits.map((h) => h.method + ' ' + h.path),
      [
        'GET /Authentication/Login',
        'POST /Authentication/LoginAction',
        'GET /OzetRaporlar/List',
        'GET /BranchReportData/SummaryBranch',
      ],
    );
    const form = new URLSearchParams(hits[1].body);
    assertEquals(form.get('UygulamaTipi'), '3');
    assertEquals(form.get('UserName'), 'qa-user');
    assertEquals(form.get('Password'), password);
    assertEquals(form.get('__RequestVerificationToken'), issued[0].field);
    assert(hits[1].ctype!.startsWith('application/x-www-form-urlencoded'));
    const q = (i: number) => new URLSearchParams(hits[i].search);
    assertEquals(q(2).get('durum'), 'bugun');
    assertEquals(q(3).get('durum'), 'bugun');
    assertEquals(q(3).get('branchId'), '25');
    assertEquals(logged, []);
  },
});

Deno.test({
  ...opts,
  name: 'yesterday: durum=dun on the list and on every shop; the day argument changes nothing',
  fn: async () => {
    setup();
    shops = [{ id: '25', name: 'A' }, { id: '31', name: 'B' }];
    amounts = { '25': 10, '31': 5 };
    assertEquals(await fetchSalesTotal('2026-03-04', true), '15,00');
    for (const h of hits.slice(2)) {
      assertEquals(new URLSearchParams(h.search).get('durum'), 'dun');
    }
    assertEquals(hits.length, 5);
    const first = hits.map((h) => h.path + h.search);
    hits.length = 0;
    await fetchSalesTotal('1999-01-01', true);
    assertEquals(hits.map((h) => h.path + h.search), first);
  },
});

Deno.test({
  ...opts,
  name: 'two shops are summed, one request per shop in list order',
  fn: async () => {
    setup();
    shops = [{ id: '25', name: 'A' }, { id: '31', name: 'B' }];
    amounts = { '25': 100.25, '31': 200.5 };
    assertEquals(await fetchSalesTotal('2026-03-04', true), '300,75');
    assertEquals(
      hits.slice(3).map((h) => new URLSearchParams(h.search).get('branchId')),
      ['25', '31'],
    );
  },
});

Deno.test({
  ...opts,
  name: 'sums are counted in kurus',
  fn: async () => {
    const cases = [
      [0.1, 0.2, '0,30'],
      [0.1, 1234567.4, '1.234.567,50'],
      [0, 0, '0,00'],
    ];
    for (const [a, b, want] of cases) {
      setup();
      shops = [{ id: '25', name: 'A' }, { id: '31', name: 'B' }];
      amounts = { '25': a, '31': b };
      const total = await fetchSalesTotal('2026-03-04', false);
      assertEquals(total, want);
    }
  },
});

Deno.test({
  ...opts,
  name: 'a total of 0 is a real total',
  fn: async () => {
    setup();
    shops = [{ id: '25', name: 'A' }];
    amounts = { '25': 0 };
    const total = await fetchSalesTotal('2026-03-04', false);
    assertEquals(total, '0,00');
  },
});

Deno.test({
  ...opts,
  name: 'every cookie of the sign-in goes with the list and every shop request, name=value only',
  fn: async () => {
    setup();
    shops = [{ id: '25', name: 'A' }, { id: '31', name: 'B' }];
    amounts = { '25': 1, '31': 2 };
    await fetchSalesTotal('2026-03-04', false);
    for (const idx of [2, 3, 4]) {
      const parts = hits[idx].cookie!.split('; ');
      const expected = [
        `ASP.NET_SessionId=${cookieVal}`,
        'PRSIG=sig-qa',
        'PRAUT=aut-qa',
        'VGMSTRS=g-qa',
        'ATYPE=1',
        'PRTYPE=2',
        `__RequestVerificationToken=${issued[0].cookie}`,
        `VBRS=visit-${issued[0].cookie}`,
      ];
      expected.forEach((e) => assert(parts.includes(e)));
      parts.forEach((p) => assert(!/expires|path=|httponly|secure|samesite|GMT/i.test(p)));
    }
  },
});

Deno.test({
  ...opts,
  name: 'a cookie set again by the sign-in replaces the old value: one of that name, the new one',
  fn: async () => {
    setup();
    onLogin = () => {
      const h = loginCookies();
      h.append('set-cookie', 'VBRS=again-qa; path=/');
      return new Response(null, { status: 302, headers: h });
    };
    shops = [{ id: '25', name: 'A' }];
    amounts = { '25': 1 };
    await fetchSalesTotal('2026-03-04', false);
    for (const idx of [2, 3]) {
      const parts = hits[idx].cookie!.split('; ');
      assertEquals(parts.filter((p) => p.startsWith('VBRS=')), ['VBRS=again-qa']);
    }
  },
});

Deno.test({
  ...opts,
  name: 'a cookie set again by the list page replaces the old value in the shop requests',
  fn: async () => {
    setup();
    onList = () => new Response(page(), { headers: { 'set-cookie': 'PRAUT=new-qa; path=/' } });
    onShop = () => shopReply('25', 1);
    shops = [{ id: '25', name: 'A' }];
    amounts = { '25': 1 };
    await fetchSalesTotal('2026-03-04', false);
    const parts = hits[3].cookie!.split('; ');
    assertEquals(parts.filter((p) => p.startsWith('PRAUT=')), ['PRAUT=new-qa']);
  },
});

Deno.test({
  ...opts,
  name: 'trailing slashes on SALES_SOURCE_URL are stripped',
  fn: async () => {
    setup({ SALES_SOURCE_URL: base + '///' });
    await fetchSalesTotal('2026-03-04', false);
    const paths = hits.map((h) => h.path);
    assertEquals(paths, [
      '/Authentication/Login',
      '/Authentication/LoginAction',
      '/OzetRaporlar/List',
      '/BranchReportData/SummaryBranch',
    ]);
  },
});

Deno.test({
  ...opts,
  name: 'the login page is loaded first and no login is rejected',
  fn: async () => {
    setup();
    await fetchSalesTotal('d', false);
    assertEquals(hits[0].method + ' ' + hits[0].path, 'GET /Authentication/Login');
    assertEquals(rejectedLogins, 0);
  },
});

Deno.test({
  ...opts,
  name: 'a sign-in that sets no new cookie => login at step action, no list request',
  fn: async () => {
    for (const cfg of [{ SALES_SOURCE_PASSWORD: 'wrong-x' }, {}]) {
      setup(cfg);
      onLogin = () => new Response(null, { status: 302 });
      await failsAt('login', 'action');
      assertEquals(hits.length, 2);
    }
  },
});

Deno.test({
  ...opts,
  name: 'login refused => login, no list request',
  fn: async () => {
    const replies = [
      () => new Response('<html>no</html>', { status: 200 }),
      () => new Response(null, { status: 401 }),
      () => new Response('err', { status: 500, headers: loginCookies() }),
    ];
    for (const reply of replies) {
      setup();
      onLogin = reply;
      await failsAt('login', 'action');
      assertEquals(hits.length, 2);
    }
  },
});

Deno.test({
  ...opts,
  name: 'missing config => config before any request',
  fn: async () => {
    for (const k of ['SALES_SOURCE_URL', 'SALES_SOURCE_USER', 'SALES_SOURCE_PASSWORD'] as const) {
      for (const v of [null, '']) {
        setup({ [k]: v } as any);
        await fails('config');
        assertEquals(hits.length, 0);
      }
    }
  },
});

Deno.test({
  ...opts,
  name: 'login page without the token field => login at step page',
  fn: async () => {
    setup();
    onLoginPage = () => new Response('<html>no token</html>');
    await failsAt('login', 'page');
  },
});

Deno.test({
  ...opts,
  name: 'connection refused => other at step page',
  fn: async () => {
    const l = Deno.listen({ hostname: '127.0.0.1', port: 0 });
    const port = (l.addr as Deno.NetAddr).port;
    l.close();
    setup({ SALES_SOURCE_URL: `http://127.0.0.1:${port}` });
    await failsAt('other', 'page');
  },
});

Deno.test({
  ...opts,
  name: 'a crafted 64 KB login page cannot stall the reader',
  fn: async () => {
    setup();
    onLoginPage = () =>
      new Response('<input name="__RequestVerificationToken" '.repeat(1600), {
        headers: { 'set-cookie': '__RequestVerificationToken=qa-crafted; path=/' },
      });
    const t0 = Date.now();
    let code = '';
    try {
      await fetchSalesTotal('d', false);
    } catch (e) {
      code = (e as SalesError).code;
    }
    assert(code === 'login' || code === 'shape');
    assert(Date.now() - t0 < 1000);
  },
});

Deno.test({
  ...opts,
  name: 'no shop list, or a bad one => shape at step shops, no shop request',
  fn: async () => {
    const bodies = [
      '<html>maintenance</html>',
      '<a class="dash-stat-value">37,00</a> Toplam Ciro',
      page([]),
      page([{ id: '2a', name: 'x' }]),
      page([{ id: '12345678901', name: 'x' }]),
      page([{ id: 25, name: 'x' }]),
      page([{ id: '25', name: 'x' }, { id: '25', name: 'y' }]),
      page([{ name: 'x' }]),
      '<script>branches: [{"id":"25",}],</script>',
      page(Array.from({ length: 21 }, (_, i) => ({ id: String(i + 1), name: 's' + i }))),
    ];
    for (const body of bodies) {
      await setup();
      onList = () => new Response(body);
      await failsAt('shape', 'shops');
      assert(!hits.some((h) => h.path.includes('SummaryBranch')));
    }
  },
});

Deno.test({
  ...opts,
  name: '20 shops are read, one request each',
  fn: async () => {
    setup();
    shops = Array.from({ length: 20 }, (_, i) => ({ id: String(i + 1), name: 's' + i }));
    amounts = Object.fromEntries(shops.map((s) => [s.id, 1]));
    assertEquals(await fetchSalesTotal('d', false), '20,00');
    assertEquals(hits.filter((h) => h.path.includes('SummaryBranch')).length, 20);
  },
});

Deno.test({
  ...opts,
  name: 'known limit: a shop name holding }] => shape at step shops',
  fn: async () => {
    await setup();
    onList = () => new Response(page([{ id: '25', name: 'Test }] Shop' }]));
    await failsAt('shape', 'shops');
  },
});

Deno.test({
  ...opts,
  name: 'a 1 MB list page without the block => shape at step shops in under 2 s',
  fn: async () => {
    const body = 'branches '.repeat(116000);
    await setup();
    onList = () => new Response(body);
    const t0 = performance.now();
    await failsAt('shape', 'shops');
    assert(performance.now() - t0 < 2000);
  },
});

Deno.test({
  ...opts,
  name: 'the list not 200 => login at step report, redirect not followed',
  fn: async () => {
    const statuses = [302, 301, 401, 403, 500];
    for (const status of statuses) {
      await setup();
      onList = () =>
        new Response(null, {
          status,
          headers: status < 400 ? { location: '/Authentication/Login' } : {},
        });
      await failsAt('login', 'report');
      assertEquals(hits.length, 3);
    }
  },
});

Deno.test({
  ...opts,
  name: 'a shop that says not ok => shape at step shop',
  fn: async () => {
    await setup();
    onShop = () => shopReply('25', 0, { ok: false, error: 'x' });
    await failsAt('shape', 'shop');
  },
});

Deno.test({
  ...opts,
  name: 'ciro missing, text, null, negative, not finite, or ok not true => shape at step shop',
  fn: async () => {
    const makes = [
      () => new Response('{"id":"25","ok":true}'),
      () => shopReply('25', '12'),
      () => shopReply('25', null),
      () => shopReply('25', -1),
      () => new Response('{"id":"25","ok":true,"ciro":1e999}'),
      () => shopReply('25', 5, { ok: 'true' }),
      () => new Response('{"id":"25","ok":true,"ciro":1'),
      () => new Response('<html>login</html>'),
      () => new Response('null'),
    ];
    for (const make of makes) {
      await setup();
      onShop = make;
      await failsAt('shape', 'shop');
    }
  },
});

Deno.test({
  ...opts,
  name: 'one bad shop among good ones => no partial total',
  fn: async () => {
    setup();
    shops = [{ id: '25', name: 'A' }, { id: '31', name: 'B' }, { id: '40', name: 'C' }];
    onShop = (_r, h) => {
      const id = new URLSearchParams(h.search).get('branchId')!;
      return shopReply(id, 5, id === '31' ? { ok: false } : {});
    };
    await failsAt('shape', 'shop');
  },
});

Deno.test({
  ...opts,
  name: 'an answer for another shop => shape at step shop, no total',
  fn: async () => {
    await setup();
    onShop = () => shopReply('25', 5);
    await failsAt('shape', 'shop');
  },
});

Deno.test({
  ...opts,
  name: 'shop answer 302/301/401/403 => login at step shop, redirect not followed',
  fn: async () => {
    const statuses = [302, 301, 401, 403];
    for (const status of statuses) {
      await setup();
      onShop = () =>
        new Response(null, {
          status,
          headers: status < 400 ? { location: '/Authentication/Login' } : {},
        });
      await failsAt('login', 'shop');
      assertEquals(hits.length, 4);
    }
  },
});

Deno.test({
  ...opts,
  name: 'shop answer 500 or 404 => other at step shop',
  fn: async () => {
    const statuses = [500, 404];
    for (const status of statuses) {
      await setup();
      onShop = () => new Response(null, { status });
      await failsAt('other', 'shop');
    }
  },
});

Deno.test({
  ...opts,
  name: 'an endless shop answer is cut at 1 MB => shape at step shop, quickly',
  fn: async () => {
    setup();
    let sent = 0,
      cancelled = false;
    const chunk = new TextEncoder().encode('y'.repeat(65536));
    onShop = () =>
      new Response(
        new ReadableStream({
          async pull(c) {
            if (sent >= 8 * 1024 * 1024) return await new Promise(() => {});
            sent += chunk.length;
            c.enqueue(chunk);
          },
          cancel() {
            cancelled = true;
          },
        }),
      );
    const t0 = Date.now();
    await failsAt('shape', 'shop');
    assert(Date.now() - t0 < 5000);
    assert(sent < 8 * 1024 * 1024);
    await new Promise((r) => setTimeout(r, 200));
    assert(cancelled);
  },
});

Deno.test({
  ...opts,
  name: 'one 15 s limit over all requests: slow list plus slow shop => timeout at step shop',
  fn: async () => {
    setup();
    onList = async () => {
      await new Promise((r) => setTimeout(r, 8000));
      return new Response(page());
    };
    onShop = async () => {
      await new Promise((r) => setTimeout(r, 9000));
      return shopReply('25', 1);
    };
    const t0 = Date.now();
    await failsAt('timeout', 'shop');
    const el = Date.now() - t0;
    assert(el >= 14000 && el < 16500);
  },
});

Deno.test({
  ...opts,
  name: 'slow login post => timeout at step action',
  fn: async () => {
    setup();
    onLogin = async () => {
      await new Promise((r) => setTimeout(r, 16000));
      return new Response(null, { status: 302, headers: loginCookies() });
    };
    await failsAt('timeout', 'action');
  },
});

Deno.test({
  ...opts,
  name: 'slow list page => timeout at step report',
  fn: async () => {
    setup();
    onList = async () => {
      await new Promise((r) => setTimeout(r, 16000));
      return new Response(page());
    };
    await failsAt('timeout', 'report');
  },
});

Deno.test({
  ...opts,
  name: 'teardown',
  fn: async () => {
    for (const k of ['SALES_SOURCE_URL', 'SALES_SOURCE_USER', 'SALES_SOURCE_PASSWORD']) Deno.env.delete(k);
    await server.shutdown();
  },
});
