// Mark as read and Reply from a notification button.
//
// The push handler on the phone has no Supabase session, so it cannot call
// mark_read or send a message. Instead each push carries an action token
// (_shared/action_token.ts) that notify-on-message signed for exactly one
// member, one conversation, one device and a short time. This function checks
// the token and has the database act as that member
// (public.notification_action), which applies every ordinary rule: the
// member's access, current membership, the one-device rule, rate limit.
//
// Deployed with --no-verify-jwt: the phone has no JWT, the token is the
// credential. Request (POST, JSON):
//   { token, conversation_id, action: 'mark_read' | 'reply', id?, body? }
// `id` (a v4 uuid made on the phone) and `body` are required for 'reply'; a
// retry with the same id never sends twice.
// Answers { ok: true } (200), or { error } with:
//   400 bad_request   malformed request
//   403 not_permitted a refused ticket (forged, altered, expired or malformed
//                     token, or wrong conversation or action for it), or no
//                     longer allowed (member left, device replaced, access off)
//   405 method        not a POST
//   409 id_in_use     the reply id already belongs to a different message
//   429 rate_limited  20 actions per member per minute
//   500 failed        anything else (safe to retry)
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { verifyActionToken } from '../_shared/action_token.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// A reply is at most 4000 characters (4 bytes each at worst) plus a token and
// two ids; anything bigger is refused before it is read or reaches the database.
const MAX_REQUEST_BYTES = 20000;
const MAX_REPLY_CHARS = 4000;

const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return reply(405, { error: 'method' });
  if (Number(req.headers.get('content-length') ?? 0) > MAX_REQUEST_BYTES) {
    return reply(400, { error: 'bad_request' });
  }
  const text = await req.text().catch(() => '');
  if (text.length > MAX_REQUEST_BYTES) return reply(400, { error: 'bad_request' });
  let q: Record<string, unknown> | null = null;
  try {
    q = JSON.parse(text);
  } catch { /* q stays null: bad_request below */ }
  const { token, conversation_id: conversation, action, id, body } = q ?? {};
  if (
    typeof token !== 'string' ||
    typeof conversation !== 'string' || !UUID.test(conversation) ||
    (action !== 'mark_read' && action !== 'reply') ||
    (action === 'reply' &&
      (typeof id !== 'string' || !UUID.test(id) || typeof body !== 'string' ||
        [...body].length > MAX_REPLY_CHARS))
  ) return reply(400, { error: 'bad_request' });

  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const actionSecret = Deno.env.get('ACTION_TOKEN_SECRET');
  // New key first; the service-role key still verifies tokens sent before the rollout (they expire within an hour). With no ACTION_TOKEN_SECRET (never created) only the service-role key is tried, so those tokens keep working.
  if (!actionSecret) console.warn('ACTION_TOKEN_SECRET not set: only old-key tokens verify');
  const claims = await verifyActionToken(token, actionSecret ? [actionSecret, key] : [key]);
  if (!claims || claims.c.toLowerCase() !== conversation.toLowerCase() || !claims.a.includes(action)) {
    return reply(403, { error: 'not_permitted' });
  }

  const db = createClient(Deno.env.get('SUPABASE_URL')!, key);

  // The admin chat takes no notification action: never a reply, never a read mark.
  const { data: chat, error: chatError } = await db.from('conversations').select('admin_chat').eq('id', conversation).maybeSingle();
  if (chatError) {
    console.error('conversation lookup failed', chatError.code);
    return reply(500, { error: 'failed' });
  }
  if (chat?.admin_chat) return reply(403, { error: 'not_permitted' });
  const { error } = await db.rpc('notification_action', {
    p_user: claims.u,
    p_device: claims.d,
    p_conversation: conversation,
    p_action: action,
    p_id: action === 'reply' ? id : null,
    p_body: action === 'reply' ? body : null,
  });
  if (!error) return reply(200, { ok: true });

  console.error('notification_action failed', error.code);
  switch (error.code) {
    case '42501':
      return reply(403, { error: 'not_permitted' });
    case 'P0429':
      return reply(429, { error: 'rate_limited' });
    case '23505':
      return reply(409, { error: 'id_in_use' });
    case '22023':
      return reply(400, { error: 'bad_request' });
    default:
      return reply(500, { error: 'failed' });
  }
});
