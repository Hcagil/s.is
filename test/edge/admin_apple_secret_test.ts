import { assert, assertEquals } from 'jsr:@std/assert@1';

const secret = 'qa-apple-0001';
Deno.env.set('SUPABASE_URL', 'http://stub.local');
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', 'qa-service-role-0002');
Deno.env.set('ADMIN_APPLE_SECRET', secret);
const calls: string[] = [];
globalThis.fetch = async (input: RequestInfo | URL) => {
  calls.push(
    typeof input === 'string'
      ? input
      : input instanceof URL
        ? input.href
        : input.url,
  );
  return Response.json({}, { status: 404 });
};
const handlers: ((req: Request) => Response | Promise<Response>)[] = [];
(globalThis as Record<string, unknown>).EdgeRuntime = { waitUntil: () => {} };
Object.defineProperty(Deno, 'serve', {
  configurable: true,
  writable: true,
  value: (h: (req: Request) => Response | Promise<Response>) => {
    handlers.push(h);
    return { finished: Promise.resolve(), shutdown: () => Promise.resolve() };
  },
});
await import('../../supabase/functions/admin-apple/index.ts');
const fn = handlers.at(-1)!;
const uuid = '44444444-4444-4444-8444-444444444444';

async function call(
  headers: Record<string, string>,
  body = JSON.stringify({ job_id: uuid }),
) {
  const req = new Request('http://localhost/admin-apple', {
    method: 'POST',
    headers,
    body,
  });
  const res = await fn(req);
  return {
    status: res.status,
    json: await res.json(),
    bodyUsed: req.bodyUsed,
  };
}

const opts = { sanitizeOps: false, sanitizeResources: false };

Deno.test({
  ...opts,
  name: 'admin-apple secret: no header',
  fn: async () => {
    const { status, json, bodyUsed } = await call({});
    assertEquals(status, 401);
    assertEquals(json, { error: 'unauthorized' });
    assertEquals(bodyUsed, false);
    assertEquals(calls.length, 0);
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: wrong header same length',
  fn: async () => {
    const wrong = secret.slice(0, -1) + '9';
    const { status, json, bodyUsed } = await call({
      'x-admin-apple-secret': wrong,
    });
    assertEquals(status, 401);
    assertEquals(json, { error: 'unauthorized' });
    assertEquals(bodyUsed, false);
    assertEquals(calls.length, 0);
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: header different length',
  fn: async () => {
    const variants = [
      secret + 'x',
      secret.slice(0, -1),
      '',
    ];
    for (const h of variants) {
      const { status, json, bodyUsed } = await call({
        'x-admin-apple-secret': h,
      });
      assertEquals(status, 401);
      assertEquals(json, { error: 'unauthorized' });
      assertEquals(bodyUsed, false);
      assertEquals(calls.length, 0);
    }
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: right header bad uuid body',
  fn: async () => {
    const { status, json } = await call({
      'x-admin-apple-secret': secret,
    }, JSON.stringify({ job_id: 'not-a-uuid' }));
    assertEquals(status, 400);
    assertEquals(json, { error: 'bad_request' });
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: right header non-json body',
  fn: async () => {
    const { status, json } = await call({
      'x-admin-apple-secret': secret,
    }, 'not json');
    assertEquals(status, 400);
    assertEquals(json, { error: 'bad_request' });
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: env unset',
  fn: async () => {
    const old = Deno.env.get('ADMIN_APPLE_SECRET');
    try {
      Deno.env.delete('ADMIN_APPLE_SECRET');
      const { status: s1 } = await call({
        'x-admin-apple-secret': 'anything',
      });
      const { status: s2 } = await call({
        'x-admin-apple-secret': '',
      });
      assertEquals(s1, 401);
      assertEquals(s2, 401);
    } finally {
      if (old !== undefined) Deno.env.set('ADMIN_APPLE_SECRET', old);
    }
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: GET request',
  fn: async () => {
    const req = new Request('http://localhost/admin-apple', {
      method: 'GET',
      headers: { 'x-admin-apple-secret': secret },
    });
    const res = await fn(req);
    assertEquals(res.status, 405);
  },
});

Deno.test({
  ...opts,
  name: 'admin-apple secret: wrong header with valid body',
  fn: async () => {
    const wrong = secret.slice(0, -1) + '9';
    const { status } = await call(
      { 'x-admin-apple-secret': wrong },
      JSON.stringify({ job_id: uuid }),
    );
    assertEquals(status, 401);
    assertEquals(calls.length, 0);
  },
});
