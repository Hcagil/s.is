import { assert, assertEquals } from 'jsr:@std/assert@1';
import { ACTION_TTL_SECONDS, sha256Hex, signActionToken } from '../../supabase/functions/_shared/action_token.ts';

const serviceKey = 'qa-service-role-key-0001';
const actionSecret = 'qa-action-0002';
Deno.env.set('SUPABASE_URL', 'http://stub.local');
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', serviceKey);
const calls: string[] = [];
globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = typeof input === 'string'
    ? input
    : input instanceof URL
    ? input.href
    : input.url;
  calls.push(url);
  if (url.includes('/rest/v1/conversations')) return Response.json({ admin_chat: false });
  if (url.includes('/rest/v1/rpc/notification_action')) return Response.json(null, { status: 200 });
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
await import('../../supabase/functions/notification-action/index.ts');
const action = handlers.at(-1)!;

const conv = '11111111-1111-4111-8111-111111111111';
async function mint(secret: string, over = {}) {
  return signActionToken(
    {
      u: '22222222-2222-4222-8222-222222222222',
      c: conv,
      d: await sha256Hex('device-token'),
      a: ['mark_read', 'reply'],
      e: Math.floor(Date.now() / 1000) + 600,
      ...over,
    },
    secret,
  );
}
async function post(body: unknown): Promise<{ status: number; json: any }> {
  const req = new Request('http://localhost/notification-action', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  const res = await action(req);
  const json = await res.json();
  return { status: res.status, json };
}

const opts = { sanitizeOps: false, sanitizeResources: false };

Deno.test({
  ...opts,
  name: 'action secret: secret set, token signed with actionSecret -> 200 and one rpc call',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint(actionSecret);
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 200);
    assertEquals(json, { ok: true });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      1,
    );
  },
});

Deno.test({
  ...opts,
  name: 'action secret: secret set, token signed with serviceKey (grace) -> 200 and one rpc call',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint(serviceKey);
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 200);
    assertEquals(json, { ok: true });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      1,
    );
  },
});

Deno.test({
  ...opts,
  name: 'action secret: secret set, token signed with unrelated key -> 403 not_permitted, zero rpc calls',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint('qa-unrelated-key-0003');
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 403);
    assertEquals(json, { error: 'not_permitted' });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      0,
    );
  },
});

Deno.test({
  ...opts,
  name: 'action secret: secret UNSET -> service-key token still works (200, one rpc call)',
  async fn() {
    calls.length = 0;
    Deno.env.delete('ACTION_TOKEN_SECRET');
    const token = await mint(serviceKey);
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 200);
    assertEquals(json, { ok: true });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      1,
    );
  },
});

Deno.test({
  ...opts,
  name: 'action secret: secret UNSET -> actionSecret token and an unrelated-key token are refused (403 not_permitted, zero rpc calls, never 500)',
  async fn() {
    calls.length = 0;
    Deno.env.delete('ACTION_TOKEN_SECRET');
    const token1 = await mint(actionSecret);
    const { status: s1, json: j1 } = await post({
      token: token1,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(s1, 403);
    assertEquals(j1, { error: 'not_permitted' });

    const token2 = await mint('qa-unrelated-key-0003');
    const { status: s2, json: j2 } = await post({
      token: token2,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(s2, 403);
    assertEquals(j2, { error: 'not_permitted' });

    assertEquals(calls.length, 0);
  },
});

Deno.test({
  ...opts,
  name: 'action secret: secret EMPTY string behaves like unset',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', '');
    const token1 = await mint(serviceKey);
    const { status: s1, json: j1 } = await post({
      token: token1,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(s1, 200);
    assertEquals(j1, { ok: true });

    const token2 = await mint(actionSecret);
    const { status: s2, json: j2 } = await post({
      token: token2,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(s2, 403);
    assertEquals(j2, { error: 'not_permitted' });

    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      1,
    );
  },
});

Deno.test({
  ...opts,
  name: 'action secret: old-build request shape with actionSecret token -> 200 ok:true',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint(actionSecret);
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'reply',
      id: '33333333-3333-4333-8333-333333333333',
      body: 'hi',
    });
    assertEquals(status, 200);
    assertEquals(json, { ok: true });
  },
});

Deno.test({
  ...opts,
  name: 'action secret: 400s with secret UNSET: missing token, bogus action, bad conversation_id',
  async fn() {
    calls.length = 0;
    Deno.env.delete('ACTION_TOKEN_SECRET');
    const cases = [
      { body: { conversation_id: conv, action: 'mark_read' }, err: 'bad_request' },
      { body: { token: 'x', conversation_id: conv, action: 'bogus' }, err: 'bad_request' },
      { body: { token: 'x', conversation_id: 'not-a-uuid', action: 'mark_read' }, err: 'bad_request' },
    ];
    for (const { body, err } of cases) {
      const { status, json } = await post(body);
      assertEquals(status, 400);
      assertEquals(json, { error: err });
    }
    assertEquals(calls.length, 0);
  },
});

Deno.test({
  ...opts,
  name: 'action secret: token signed by actionSecret with past expiry -> 403',
  async fn() {
    calls.length = 0;
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const past = Math.floor(Date.now() / 1000) - 10;
    const token = await mint(actionSecret, { e: past });
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 403);
    assertEquals(json, { error: 'not_permitted' });
  },
});
