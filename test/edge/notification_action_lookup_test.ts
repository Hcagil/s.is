import { assert, assertEquals } from 'jsr:@std/assert@1';
import { ACTION_TTL_SECONDS, sha256Hex, signActionToken } from '../../supabase/functions/_shared/action_token.ts';

const serviceKey = 'qa-service-role-key-0001';
const actionSecret = 'qa-action-0002';
Deno.env.set('SUPABASE_URL', 'http://stub.local');
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', serviceKey);
const calls: string[] = [];

// mutable reply for conversations
let convReply: () => Response = () => Response.json({ admin_chat: false });

globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
  const url = typeof input === 'string'
    ? input
    : input instanceof URL
    ? input.href
    : input.url;
  calls.push(url);
  if (url.includes('/rest/v1/conversations')) return convReply();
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
  name: 'lookup error: convReply 500 -> 500 and no rpc call',
  async fn() {
    calls.length = 0;
    convReply = () => Response.json({ message: 'boom', code: 'XX000' }, { status: 500 });
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint(actionSecret);
    const { status, json } = await post({
      token,
      conversation_id: conv,
      action: 'mark_read',
    });
    assertEquals(status, 500);
    assertEquals(json, { error: 'failed' });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      0,
    );

    // reply action
    calls.length = 0;
    const { status: s2, json: j2 } = await post({
      token,
      conversation_id: conv,
      action: 'reply',
      id: '33333333-3333-4333-8333-333333333333',
      body: 'hi',
    });
    assertEquals(s2, 500);
    assertEquals(j2, { error: 'failed' });
    assertEquals(
      calls.filter((u) => u.includes('rpc/notification_action')).length,
      0,
    );
  },
});

Deno.test({
  ...opts,
  name: 'staff chat: convReply admin_chat true -> 403 and no rpc call',
  async fn() {
    calls.length = 0;
    convReply = () => Response.json({ admin_chat: true });
    Deno.env.set('ACTION_TOKEN_SECRET', actionSecret);
    const token = await mint(actionSecret);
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
  name: 'normal chat: convReply admin_chat false -> 200 and one rpc call',
  async fn() {
    calls.length = 0;
    convReply = () => Response.json({ admin_chat: false });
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
