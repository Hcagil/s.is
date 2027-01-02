# Security model

Source of truth: [DESIGN.md §4](DESIGN.md).

Postgres Row Level Security is the only authority. The client is untrusted.

### Schemas

- `app_private` — not exposed through the API and revoked from `anon` and
  `authenticated`; RLS enabled as well.
  - `allowlist(email text primary key, added_at)` — stored normalised, with a
    `check (email = lower(btrim(email)))`; compared against the normalised,
    confirmed `auth.users` email
  - `active_sessions(user_id primary key, session_id uuid, session_created_at)`
    — note this cascades from `auth.users`, **not** from `auth.sessions`, so a
    row here can outlive the session it names. Anything deciding access must
    re-check `auth.sessions` as `has_app_access()` does; a push path that
    trusted this table alone would have notified a revoked device.
  - `device_tokens(user_id, token, platform, shows_itself, session_id, updated_at)`
    — push delivery addresses. One row per member: registering replaces, so a
    replaced phone stops being notified when it stops being able to read.
    `session_id` is the JWT session that registered the token, recorded by
    `register_device_token` (the client sends none). The server gate: a token
    is a push target only while `session_id` is still the member's row in
    `active_sessions` **and** still exists in `auth.sessions`, on every
    platform; a null (unbound) token is never a target. Sign-in on another
    device, sign-out and revocation each break that match on their own.
  - `push_receipts(user_id, message_id, stage, error, build, ...)` — what
    became of each push on a phone. RLS on, no policy, no grant. Written only
    by `public.report_push_receipts(jsonb)` (security definer, app access
    required, `authenticated` only): rows are always `auth.uid()`'s, invalid
    stages are skipped, errors cut to 300 characters, 100 per call, newest 500
    kept per member. Never holds message text. An admin note the phone could
    not open adds one row with its fixed reason code (`admin_note ...
    peek=<code>`); any member can send such text, so filter by the owner's
    `user_id` when reading.
- `public` — RLS enabled on every table; policies use the helpers below.
  - `profiles(user_id pk → auth.users, display_name, created_at)` — created by
    a trigger on `auth.users` insert.
    Stored preference `profiles.app_language` (`en` or `tr`, null = unknown, treated as Turkish): the language the app shows, written by the member's own app (column update grant, `profiles_update_own` pins the row; the bot cannot). It is not in the column-level select grant, so no client reads it; only `app_private.messages_bot_intro()` (security definer) reads it, to pick the language of SIS Destek's automatic first line.
  - `app_config(id = 1, min_supported_build int)` — single row, readable by an
    **active allowlisted member** (`has_app_access()`), never writable from the
    client. The latest available build is not stored: Google Play reports it to
    the app.
  - `conversations`, `conversation_members`, `messages` — every policy is
    `has_app_access()` **and** membership. A conversation is a group when it
    has a `title`; a 1:1 has a unique `direct_key`.
  - **Membership windows (v0.23).** `conversation_members` keeps history:
    `role` (`admin`|`member`), `left_at`/`left_reason` (null = current),
    `history_from`. Leaving or removal keeps the row; a returning member gets
    a new row, so one person can have several windows. `is_member` = a
    current row (every action: send, edit, delete, reply, group picture,
    typing, read marks, admin actions); `was_member` = any row (the
    conversation row itself). Messages are readable only inside a window —
    `app_private.message_readable(m)`: `history_from ≤ created_at` and, for a
    past row, `created_at ≤ left_at`. `messages_read`, `search_messages`,
    attachment reads (plus the uploader's own object at any time if she was
    ever a member — before her message exists and after `delete_message`)
    and the reply check all use it. `unread_counts`, push and the `typing:`/`reads:`
    topics use current membership only; `mark_read` never marks past
    `left_at`. Seeing another member's row and name requires the caller's
    readable window (`history_from` to `left_at`) to overlap that row's
    presence (`joined_at` to `left_at`), so a departed member never learns
    who joined later and a member added without history never sees who left
    before; a member added with history sees everyone who has ever been in
    the group. `add_members(with_history=false)` sets `history_from = now()`.
  - **Admins.** `leave_group`, `remove_member`, `add_members`, `set_admin`
    are security-definer RPCs: allowlist + active session, groups only (a 1:1
    is refused), admin actions need a current admin, invitees must be
    allowlisted and reachable (all or nothing). Each takes a per-group
    advisory lock first; a deferred constraint trigger on role and
    membership changes refuses any transaction that leaves a group with
    members but no admin; and when an account is deleted, or anyone leaves
    while no other admin would remain, the longest-standing current member
    is promoted. The group's
    creator is its admin; the last admin leaving promotes the
    longest-standing current non-bot member; the sole admin demoting
    themselves promotes the oldest non-bot member the same way (refused with
    'a group needs at least one admin' if none exists); an admin cannot
    remove themselves.
    `delete_group` and `delete_direct_chat` are refused ('not permitted').
    `close_group(conversation)` (security definer, current admin only, never
    a bot, groups only, not twice) sets `conversations.closed_at/closed_by`,
    writes a `closed` event and removes every current member in one
    transaction (`left_reason='removed'`, `conversation_members.closed_by`,
    so old apps keep working); it cannot be undone, and `add_members` then
    refuses ('not permitted'). The Debug group may be closed like any group.
    `app_private.drop_group_if_unused` has no client grant; `leave_group`
    and `close_group` call it, and it deletes a group with no current member and no message
    (queueing its group photo in `storage_removal_queue` for removal); the
    Debug group and system chats are exempt.
  - **`group_events`** (left/removed/added; `picture`, `pinned` and `closed` are hidden from the table and served by their own RPCs): RLS, SELECT only for current
    admins and only from their own `history_from`, written only by those
    RPCs, not in the Realtime publication, never read by previews, unread
    counts, search or push.
    The `group_member_events(conversation)` RPC (security definer, app access
    required) returns only `left`, `removed` and `closed` events to any member, inside
    the window the caller may read (`history_from` to `left_at`); the table
    stays admin-only.
  - Accepted leftovers (v0.23): a private Realtime channel joined before
    leaving keeps receiving typing and read broadcasts until it is rejoined
    (authorisation is checked at join; the same holds for a revoked session;
    the app leaves those channels as soon as it sees it has left; a joined
    `admin_view` channel likewise keeps getting id-only nudges after its
    session is revoked until it rejoins, and the app leaves it on lock and
    background); a message
    edited within its 6-hour window after someone left shows the edit to
    them; a departed member still sees later leaves, removals and role
    changes of members whose time in the group overlapped hers.
  - `messages` inserts: `authenticated` may insert exactly `id,
    conversation_id, sender_id, body, attachment_path, attachment_preview,
    attachment_name, attachment_mime, attachment_size, attachment_duration_ms,
    attachment_waveform, voice_transcript, reply_to, forwarded, link_preview,
    photo_group`; `created_at`, `deleted`, `deleted_at` and
    `edited_at` stay server-assigned, and there is no UPDATE or DELETE
    privilege (edits and deletes go through `edit_message` /
    `delete_message`). The `id` is proposed by the phone (a random v4 UUID),
    so a send queued offline can be retried safely: the primary key refuses
    an id that already exists. Any UUID is accepted, so **nothing may trust a
    message id to be server-generated or unpredictable** — never key an
    authorisation decision, storage path or topic on it. The app treats a
    duplicate-key answer as "already sent" only when the stored row is the
    caller's own, in the same conversation, with the same body (a locked text:
    the same ciphertext, which the queue keeps so a retry sends the same bytes
    and an encrypted text is never locked twice) (and, when the retried message
    is a reply, the same reply target); otherwise the send fails. Accepted leftover risk: a member who already
    knows a message id learns whether that message exists.
  - `messages.photo_group` (a uuid, null for every message but the photos of
    an album) is only a grouping label: each photo is its own message with
    its own access rule, so knowing or guessing a group id reveals nothing.
    It is insert-only like the other columns (no UPDATE privilege), and the
    `messages_photo_group_check` constraint allows it only on a stored photo
    (an image, not a file or video; a message deleted for everyone may keep
    the value). The app folds photos into one bubble only when they share the
    group AND the sender, so a member cannot pull another member's photos
    into their own album. Nothing filters on it, so it has no index.
  - Unsent text and the replied-to message's id are kept per account and chat
    in the encrypted on-phone store (table `drafts`), never sent or logged; the
    row goes when the text is sent or cleared, the chat is deleted or left, or
    the store is erased. Queued unsent messages (text, files,
    videos, places, stickers) are stored in the encrypted on-phone store (table
    `send_queue`, see "On-phone message store"), never in shared_preferences,
    so an unsent text is not readable from a copy of the app's files; a locked
    text waits there as its ciphertext, plus the plain text it was typed as
    (needed to show it and to retry a refusal). The old preferences key is
    moved into the store at the first start and removed. The queue is erased
    with the store at sign-out; files the queue copied into the app's own
    folders are deleted then too. They are personal data under the on-phone
    storage posture.
  - `messages.attachment_path` points into the private `attachments` storage
    bucket, keyed `<conversation_id>/<file>`. The storage policies ask the same
    membership question the table policies ask, so there is one access rule and
    not two that can drift.
  - `messages.link_preview` (a link card) is validated by the
    `messages_link_preview_guard` trigger (security invoker, errcode LNKP1):
    fixed keys, text without control, invisible or markup characters, an
    http(s) url that appears in the body, plain text messages only; an edit
    or a delete for everyone drops the card. Its picture sits in the private
    `link-previews` bucket as `<conversation_id>/<message_id>.jpg`, and the
    card may name only that path, only if the sender uploaded it (unique per
    message). The read policy copies `attachments`: the uploader before the
    message exists, then only through a readable message whose card names the
    picture. The sender's phone reads the page: redirects are followed by hand
    (at most 5, never https to http), and the page, every hop and the picture
    must resolve to public addresses only (loopback, private, link-local,
    CGNAT, ULA, multicast, documentation and special ranges, and the IPv4
    inside NAT64 and 6to4 addresses, are refused). A failed, empty or slow
    (3 s) lookup refuses. The connection goes to the exact address that was
    checked (a custom connection factory), and for https the certificate is
    checked against the original host name, so a DNS answer that changes
    afterwards cannot redirect it. The whole fetch is capped at 9 s, the
    page at 300000 bytes, the picture at 3000000 bytes and 16 megapixels
    (checked before decoding). Readers see the site only if they tap the card.
    The card's url must appear in the body as a whole link (after the start,
    whitespace, a bracket or a quote; before whitespace, the end or closing
    punctuation), not inside a longer word or address. Addresses of the form
    `::a.b.c.d` are refused like `::` and `::1`; an international host name is
    looked up and checked in its ASCII (punycode) form; each resolved address
    is tried in turn (3 s each) and the TLS handshake has its own 5 s limit.
    The video player loads only the official embed of YouTube, Instagram,
    TikTok or X in a sandboxed web view, and only after the tap (see
    `docs/DECISIONS.md`, 2026-10-11).
  - `delete_message(message)` is security definer, uses server clock
    (`created_at`, `now()`), and returns 42501 'not permitted' for all
    refusals. Senders may delete for everyone within 6 hours; within 15
    minutes it vanishes (`deleted = 'vanished'`), later leaving a
    placeholder (`deleted = 'placeholder'`). Group admins may delete any
    readable message at any time, setting `messages.deleted_by_admin`
    (server-set, not client-writable) and always leaving a placeholder.
    Delete for everyone in 1:1 chats with bot accounts
    (`app_private.bot_accounts`) is refused; delete for me is a phone-only
    action and is unaffected. All content is erased (rule L1): text,
    ciphertext, attachment columns, voice transcript, place, album group,
    sticker, link card, edit time, and reactions; the poll (`polls` row,
    options, votes) and pin are cleared. Metadata (sender, send time,
    reply target, forwarded flag) remains. `app_private.storage_removal_queue`
    lists files for removal (RLS on, no `anon`/`authenticated` grants);
    only `delete_message` fills it with the attachment, its `.t` thumbnail,
    and the link-card picture `link-previews/<conversation_id>/<message_id>.jpg`
    (always, because an earlier edit may have dropped the card while the
    picture stayed). A server sweeper later removes files after re-checking
    no live message uses the path. The 6-hour limit binds only the sender:
    the comment in migration `20260924140000_delete_for_everyone.sql` that
    `deleted_attachments` is written only "inside the 6-hour window" is
    outdated, because an admin's delete writes it at any time.
  - `profiles` rows are readable only for an allowlisted account that is the
    caller, shares a conversation with the caller, or is a contact the
    caller saved; a tag find alone does not open the row (`find_by_tag`
    returns its own single row). **Reach** (`app_private.can_reach`) is those
    three plus someone the caller found by exact tag (`app_private.tag_finds`,
    written by `find_by_tag` and `find_by_contacts`, cleared when the found member changes their
    tag); it gates contacts insert, `start_*`, `last_seen_of` and the
    `everyone` picture. Clients may select
    every column except `avatar_object` (the real picture path) and
    `avatar_visibility`; the owner reads those through `own_profile()`.
    `profiles.avatar_path` is a server-maintained copy for older builds: the
    real path only while the owner's picture setting is `everyone`, null
    otherwise. The app reads other people through `profiles_public()`
    (security definer, repeats the row rule, masks the path).
  - `contacts(owner_id, contact_id)`: one-way, owner-only read/insert/delete;
    inserting requires the contact be allowlisted and reachable.
  - `find_by_contacts(hashes)` is the second deliberate way to reach a stranger: the phone sends SHA-256 hex hashes of its contacts' lower-cased, trimmed emails (at most 2000 per call, each exactly 64 lower-case hex characters, else 22023); the server hashes the allowlisted emails of confirmed, not deleted, not banned, non-bot accounts per call and returns only those that match (the 4 `find_by_tag` columns plus the matched hash, never an email), and records each in `tag_finds` so Message works. Refused for the bot (42501). At most 3 calls per hour and 10 per 24 hours per member (`app_private.tag_lookups` kind `contacts`, serialised by an advisory lock, row written before any lookup work), `RLMT1` beyond. Nothing else is stored: no hashes, no contact data. Known limit: an email hash can be guessed, so a member could test email lists; bounded by the app gate, the caps above and allowlisted targets only.
  - `find_by_tag(tag)` is the one deliberate way to reach a stranger by name: exact
    match on the stored tag after folding (case, Turkish/Latin letters, a
    leading @), never prefix or wildcard; at most 20 calls per 10 minutes per
    member (`app_private.tag_lookups`, serialised by an advisory lock),
    `RLMT1` beyond. `is_tag_available` has its own budget (60 per 10 minutes).
  - Profile pictures: `app_private.avatar_visible_to(owner)` — the owner
    always; otherwise the owner must be allowlisted and either `everyone` and
    (reachable or saved by the owner), or `contacts` and the owner saved the
    reader; `nobody` is the owner only. Older builds that write
    `avatar_path` directly have the write mapped onto `avatar_object` by the
    same trigger, under the same folder pin. Enforced twice with the same function: `profiles_public()` /
    `find_by_tag` mask the path, and the `avatars` storage read policy
    refuses the object (download, sign, list).
  - `start_direct_conversation`, `start_group_conversation` (every invitee)
    and `last_seen_of` also require `can_reach`, so an account id learned
    elsewhere unlocks nothing.
  - Accepted leftovers: presence (`presence:members`) keys are account ids
    and stay visible to every member; a signed picture link created while the
    picture was visible works until it expires (the app never creates one).
  - Every new view or function exposed to clients revokes `anon` and
    defaults, and grants only what `authenticated` needs.

### Privileged surfaces

- `public.push_targets(uuid)` — granted to `service_role` only, revoked from
  every client role. It returns other members' delivery addresses and message
  bodies, so it exists solely for the notifier and must never be granted
  wider. It wraps `app_private.push_targets_for_message`, which keeps
  `app_private` unreachable from the API.
- The owner row (`app_private.owners`) is set once by the owner with the SQL Editor; never by the app, CI or a migration.

### Helpers and the access gate

All are `security definer` with `set search_path = ''`.

- `app_private.is_allowed_user()` — the caller's **confirmed** `auth.users`
  email (normalised) is on the allowlist. JWT claims are never trusted for
  authorisation.
- `app_private.has_app_access()` — allowed **and** the JWT's `session_id`
  equals the user's active session.
- `public.activate_session()` — RPC called by the app after sign-in.
  Atomically records the JWT's `session_id` as the active one **only if that
  session was created later** (per `auth.sessions.created_at`) than the stored
  one and the user is allowed. Token refreshes keep the session, so a replaced
  device can never re-claim access by refreshing. Returns `true` when
  this device now holds the active session.
- `public.activate_session_status()` — the same claim, answering text for the
  current app: `'active'`, `'replaced'` (allowed, another session is active)
  or `'not_allowed'` (email not on the allowlist, checked first). SECURITY
  DEFINER, `search_path = ''`, revoked from public/anon, granted to
  authenticated. `activate_session()` stays unchanged for old builds.

Consequence: one active device per user; tokens from a replaced device can
never regain access. Every read, write, RPC and Realtime delivery of
application data requires `has_app_access()`, and Realtime never substitutes
for RLS.

One deliberate exception: `public.forget_device_token()` requires only a
signed-in caller. A member whose device was just replaced has already lost
access and must still be able to stop that device receiving notifications;
gating it on `has_app_access()` would strand notifications on a phone that can
no longer open them.

`messages_read` bounds rows by the caller's own memberships:
`conversation_id = any(array(select … from conversation_members where user_id =
(select auth.uid())))`. That subquery runs under `conversation_members_read`,
which requires `has_app_access()` and membership. So **changing
`conversation_members_read` changes which messages are readable**. An
equivalence test (`messages_read_equivalence_test.sql`) compares the rows with
the explicit rule "has app access and is a member" for every kind of caller
(2026-09-27).

Profile and group pictures live in the private `avatars` bucket (JPEG only,
1 MB max). Object keys have exactly two forms, `profile/<user id>/<file>` and
`group/<conversation id>/<file>`, and any other shape resolves to no owner and
is refused. Reading a picture requires allowlist access, an active session,
and the same right as the thing it belongs to: a profile picture follows
`profiles_read`; a group picture requires membership, and only a group (never
a 1:1) can have one. Uploading or deleting is limited to the caller's own
`profile/<own id>/` folder, or to a group the caller belongs to. Objects are
never overwritten: there is no update policy, and each change uploads a new
file and removes the old one. The stored `avatar_path` values are pinned by
`app_private.avatar_path_pinned` to exactly one file directly under the
owner's own folder. `profiles_update_own` applies the pin to the member's own
row. The security-definer RPC `set_group_avatar` applies it to a group after
checking allowlist access, the active session and membership; it locks the
row and returns the path it replaced, so the client can delete that file.
The app deletes a just-uploaded file only after a definite server refusal,
never after a network failure, because the change may have committed. The
phone's photo and picture cache is emptied whenever the session ends,
including when the phone was replaced elsewhere. Accepted: files left behind
by deleted or delisted accounts are unreadable but not yet removed (roadmap).

Message search, `public.search_messages(query, conversation)`, is a
`security definer` RPC like the other public RPCs. The alternative,
running it with the caller's rights under row-level security, can't be fast:
`LIKE` and the trigram operators aren't leakproof, so RLS forces a scan of
every message. So the function repeats `messages_read` explicitly:
`has_app_access()` and `app_private.message_readable(m)`, the same functions
the policy calls. It also bounds the rows to the caller's memberships first, and
refuses a named conversation the caller is not in before any scan. **Whenever
`messages_read` changes, this function must change with it.** A pgTAP
equivalence test (`message_search_test.sql`) fails if the two drift apart.

A search needs at least three letters or digits: the function strips
everything that is not `[[:alnum:]]` and refuses the query if fewer than
three remain, in a check that runs before any scan. With fewer, or with
symbols, punctuation or emoji only, pg_trgm can find no trigram in the
pattern and falls back to reading the whole shared index, every
conversation's messages, on every call. That rule is safe only while every
character `[[:alnum:]]` accepts is also a word character to pg_trgm. The two
use different classifiers (ICU for regular expressions, libc for pg_trgm), so
the property depends on the Postgres image. It was verified over every Unicode
code point on 17.6.1.167 with ICU 15.1, and must be re-verified when that
image changes.

Accepted residual: the search runs over one shared trigram index, so its
duration still grows by about 0.2 µs for every message, in conversations the
caller can't read, that contains all of the query's trigrams. That set
includes every real match and can be much larger: `o o o` matches nothing but
touches every message that contains the word "o". It reaches about 24 ms at
100,000 such messages, whether the caller searches everywhere or one of their
own conversations. A named conversation the caller is not in costs nothing.
The residual is a bounded frequency oracle for trigrams the caller chooses.
It reveals roughly how many unreadable messages share them, never which
conversation, sender or text. It is also a load cost that grows with total
message volume, available only to allowlisted users with an active session.
Closing it would need a trigram index per conversation, which changing
membership rules out. The fix ladder reached rung 3 on this twice
(2026-09-27).

Presence, typing, read and delivery marks, per-user chat nudges and the
Admin Panels push use **private** Realtime channels. RLS on `realtime.messages`
opens only these topics: `presence:members`, `typing:<conversation id>`,
`reads:<conversation id>`, `delivered:<conversation id>` (members; reads also
need the sharing switch), `chats:<own user id>` (that user), and `admin_view`
(owner only: the policy `admin_view_receive` needs `has_app_access()` and
`is_owner()`; the payload is the new row id only, never the body), and
`panel:<person id>` (only that person, while the account holds the panel right
with app access; the payload is the new row id only). The panel for another
person has two private buckets: the person's bridge account uploads to
`panel-files`, the person to `panel-pictures`; only the two of them may read and
delete, and only in the folder named after the person's id; nothing is
overwritten; no other app account, the owner's included, has access. Any other
private topic is refused. `presence:members` needs only app access, not
conversation membership. Clients may send only on `presence:members` and
`typing:<conversation id>`, and only with their own sharing switch on; every
other topic is written by the database (`realtime.send`).

Realtime publishes **inserts and updates** (updates carry edits and "deleted
for everyone"), never deletes: `realtime.apply_rls` evaluates row-level
security for INSERT and UPDATE but delivers DELETE to every subscriber of the
table without consulting it. Generated columns such as `messages.search_text`
are not published.

### Sign-in flow

Google native sign-in (Credential Manager) → ID token →
`auth.signInWithIdToken` → profile trigger → `activate_session()` →
`allowed` | `denied` | `error(reason)`.

All requests of the Supabase client, sign-in and its renewal included, and the chat file uploads and downloads pass `SisHttpClient` (`lib/data/sis_http_client.dart`). It reads only the address, status and Retry-After, logs nothing, ends a request in which nothing moves for 2 minutes, and after a 429 (or a 503 with Retry-After) on the renewal sends no other renewal for 10 seconds to a minute, so a busy server neither signs the person out nor gets a burst.

Android requirement: an Android OAuth client registered in the same Google
Cloud project as the Web client ID, for package `com.esd.sis`, with the SHA-1
of **the Play App Signing certificate** and of the upload certificate. A
missing registration surfaces as a Credential Manager cancellation after
account selection; the app shows that reason rather than returning silently.

**Sign-up gate (before user created hook).** Google and Apple (iPhone) are the only providers. The
hosted email provider is off (since 2026-10-05; Anonymous sign-ins off,
"Allow new users to sign up" on, so Google sign-up still works); the local stack keeps email on, with confirmations off, for the
integration fixtures only. Supabase Auth runs `app_private.before_user_created`
before it creates a user and refuses (HTTP 403, message `not invited`) unless
the trimmed, lower-case address is on the allowlist and is not on a reserved
test domain (`example.com`, `example.net`, `example.org`; this covers
`sis-destek-bot@example.com`, refused even with an allowlist row). The function
has a switch, `google_only`, that also refuses any non-Google sign-up; it is
off, because the email provider is off and Apple sign-in arrives
in v0.31. A refused person leaves no `auth.users`, identity, profile or
session row. It fails closed: an error in the function is an Auth error (500)
and creates nobody; nothing catches an error and allows. Break-glass: the owner
switches the hook off in Dashboard > Authentication > Hooks. The function runs
as `supabase_auth_admin`, which holds execute on it, usage on `app_private` and
SELECT on `allowlist` (one RLS policy) and nothing else; it is not a broad
security definer. Turning `google_only` on needs Apple added to it first.

The hook is data minimisation, not the gate. It does not run for existing
users, for linking a Google sign-in to an existing user, or for the admin API,
so `has_app_access()` and the allowlist table stay authoritative. The SIS Bot
(`sis-destek-bot@example.com`) is created through the admin API and holds a
refresh token only; the hook refuses its address unconditionally, even with an
allowlist row, so public sign-up and generated links can never create it. The
local `supabase/config.toml` runs the hook too, so local matches hosted:
invited integration fixtures are on the seed allowlist and the non-invited
"stranger" fixtures are created through the admin API; pgTAP also calls the
function with crafted payloads.
A non-invited Google account now gets a 403 at sign-in, which the app shows as
the Access denied screen.

iOS: the iOS OAuth client `306417977220-vqg0ne5360a921i23quf294g8e0fjshq` is
set as `GIDClientID` in `ios/Runner/Info.plist`. The Web client is still passed as
`serverClientId`, but the iOS SDK issues the ID token with the **iOS client as
audience** (found on the first TestFlight build). The Supabase Google provider's
client list therefore holds both, Web first, comma separated; it is set in the
dashboard, not in the repository. A token for any other client is still rejected.
Restore checklist: a new or restored Supabase project needs this list (Web, iOS)
set again, or iPhone sign-in fails with "unacceptable audience".

**Sign-in errors are not shown or logged in full.** SDK and backend error text
can contain a token or an ID, so the sign-in screen shows a fixed sentence and
the device log (`sis.auth`) keeps only the error code or type. The start-up failure
screen is the same: a fixed sentence, and `sis.startup` logs only the error type.
One exception remains: an offline sign-in goes through `readableFailure`, which
logs the full error under `sis.data` (network text, never the request body; the
log exists only in debug and profile builds). Narrowing it to the type is planned
for 0.33.1.

Nonce: on iOS the Google SDK puts a `nonce` claim in the ID token, and
Supabase requires the request nonce and the token nonce to be both present or
both absent (it compares the SHA-256 hex of the request nonce with the
token's). On iOS the app makes a random 32-byte nonce (`Random.secure`), gives
Google its SHA-256 hex and gives Supabase the raw value, so a token obtained
elsewhere cannot be injected, and "Skip nonce checks" stays off. It is not
single-use: Supabase keeps no record of used nonces, so a captured token and
nonce pair is limited only by the token's expiry. The nonce is fixed for the app
process because `google_sign_in` takes it once, at initialize. Android sends
no nonce: nothing shows that Play services embeds it, and a mismatch would
break the production sign-in. Revisit with a device test.

**Sign in with Apple (iPhone only).** Native flow: the `sign_in_with_apple` package (8.2.0, `data/` only) gives an Apple identity token, which goes to `auth.signInWithIdToken(provider: apple)`. Android has no Apple button. Each attempt makes a fresh random 32-byte nonce (`Random.secure`); Apple gets its SHA-256 hex, Supabase the raw value, and "Skip nonce checks" stays off for the Apple provider. In Supabase the Apple provider needs the bundle ID `com.esd.sis` in Client IDs (the native flow accepts any listed client ID as the token audience). The Apple secret key (which Apple makes the owner rotate every 6 months) is only for the web OAuth flow, which SIS does not use. The App ID `com.esd.sis` carries the Sign in with Apple capability and `Runner.entitlements` the `com.apple.developer.applesignin` entitlement; `tool/asc_signing.py ensure --signin` turns the capability on through the App Store Connect API and replaces a profile that lacks it, and CI fails the build if the signed app has no such entitlement.

One person, one account: Supabase automatically links identities with the same verified email, so the same address through Google and Apple is one user. The allowlist applies exactly as for Google, through the same hook: an uninvited address gets the same not-invited screen and nothing is stored. A hidden email (`@privaterelay.appleid.com`, what Apple's "Hide My Email" gives) is refused twice: on the phone before any request is sent (the member stays on the sign-in screen and reads "SIS needs your real email address. In Apple's sign-in choose Share My Email and try again."), and by the hook as a server backstop, because a relay address is on no allowlist and cannot be matched to a Google account. A real Apple email that matches an existing member links to that member without the hook running. Both sign-in ways end in `activate_session()`, so one-phone-at-a-time applies to Apple unchanged, including the sign-in buttons on the "You signed in on another phone" screen.

### System account

`00000000-0000-0000-0000-00000000515e` authors the "What's new" messages: it has no email, is on no allowlist and is banned, so it cannot sign in. Never delete it: `messages.sender_id` cascades and every system message would go with it.

### SIS Bot

`sis-destek-bot@example.com` (display name SIS Destek) is an ordinary auth user created through the admin API by the owner-run `tool/sis_bot_admin.sh`; no migration or repo file holds a bot row. Migration `20261005130000_sis_bot.sql` adds `app_private.bot_accounts` (one row; `enabled` is the OFF switch, born OFF), `bot_contacts` (the owner-listed testers) and `bot_actions` (rate log), none granted to API roles.

- Confinement: a trigger on `conversation_members` admits the bot only to its Debug chat and to the 1:1 with a listed tester, always as `member`. It is never an admin and never auto-promoted (`leave_group`, `promote_on_member_deleted` and the admin guard skip it). Removing a contact deletes the bot's membership at once, so its history there is unreadable. Listing the tester again re-adds the bot, with history from that moment only.
- OFF: `has_app_access()` is false while `enabled` is false, which stops every policy and RPC at the next statement, even with a live token.
- Refused for the bot outright (even when ON): `find_by_tag`, `find_by_contacts`, `set_group_avatar`, `deliver_release_notes`, `register_device_token` (so it never gets push), profile edits, contacts, attachment upload other than one photo (below), avatar paths, and the Realtime receive and send policies (`presence:members` is project-wide).
- Rate limits, error code `RLMT2`: 20 messages per 10 minutes, 200 per 24 hours, 10 chats started per 24 hours by the bot itself (a listed tester starting a 1:1 with the bot does not count against it).
- Photos (migration `20261105120000_bot_photo_send.sql`): the bot may upload a plain photo only into a chat it is a current member of. `app_private.bot_upload_ok(name, mime)` in the `attachments_write` policy checks the name shape `<conversation>/<digits>-<first 8 hex of the bot id>.<jpg|jpeg|png|webp|gif>`, an image mime type, and at most 10 uploads per 10 minutes and 50 per 24 hours, counted under an advisory lock. The message trigger then accepts only a plain single photo (every other content column empty, except `attachment_preview`, migration `20261112120000_bot_photo_preview.sql`: the table check `messages_attachment_preview_check` bounds its shape for every row) whose stored object belongs to the bot, has an image mime type and is at most 10 MB, and charges it as one send under `RLMT2`. Every other attachment kind stays refused.
- Accepted leftover risks: the object size is not known when the upload policy runs, so an upload that is never sent is capped only by the bucket's 50 MB limit (with a leaked token, at most 50 × 50 MB of unused files per day). The image check trusts the client's claims (name extension and Content-Type); nothing reads the file's bytes, and a broken file shows as "image unavailable".
- It acts through `tool/sis_bot.sh` with its own refresh token in `.private/sis_bot.json` (mode 600, rotated on every run, locked) and never holds the service key. Revoke with `tool/sis_bot.sh revoke` (global sign-out) or, owner-run, `tool/sis_bot_admin.sh revoke` (OFF plus every session deleted).
- The admin tool takes the service key only from a file named by `SIS_SERVICE_KEY_FILE` (mode 600, owned by you, else exit 2), never from an environment variable and never from the repo; the Management API token likewise from `SUPABASE_ACCESS_TOKEN_FILE`. Run it in your own terminal, never through Claude Code `!`, and never export the key in the shell that starts Claude Code. Every run is an authentication in the owner's account and is reported.

### Push processors and the iOS residual risk

Message text in a push (title and body, worded by the recipient's preview
setting) passes through two processors: Google Firebase Cloud Messaging (FCM)
for every device, and Apple Push Notification service (APNs) as well for an
iPhone, because FCM hands iOS pushes to APNs. On Android the app draws the
notification itself and drops a push not addressed to the stored owner. On iOS
the **system** draws the alert, so the app cannot check the owner.

Residual risk, accepted (DECISIONS 2026-09-30): an iPhone signed out while
offline keeps its server session alive (the sign-out call never reached the
server), so its token stays bound to a live active session and the system
still draws its pushes until that session ends (another device signs in, or
the member is revoked). The window has no time limit: sessions have no
timebox or inactivity timeout (`[auth.sessions]` in `supabase/config.toml` is
unset). The full fix is an iOS Notification Service Extension
that checks the owner before the alert is shown; it is a follow-up.

A group's name and the sender's name also travel in the push (as separate
fields, and as an iPhone's alert title and body) under the "Name and message"
and "Only who it is from" settings; "No details" carries neither (DECISIONS
2026-10-01).

A private (encrypted) chat's push is different. Its `body` is only the
placeholder. Only when the recipient's preview is "Name and message" does it also
carry the ciphertext (`ct`, base64) and `ot` (0 or 1; 2 for a group, see "Notifications of the other kinds and of groups"), and only if the whole FCM
message fits the byte budget (else it is resent once without `ct`). FCM and APNs
see ciphertext, never the text; the text is opened on the phone (Android: a
read-only peek in a short-lived engine; iPhone: the notification service
extension), which never saves a ratchet step. On Android and on the iPhone (notification service extension) the opened text, never a ratchet step, is also saved into the `push_inbox` table of the same encrypted store (so the app shows it on its first frame), only when it was opened with a session or peer key already stored on the phone, or with the push's own `sk` after the first-message checks below (the app later opens the real row itself and the trigger replaces it), only for a chat the store already lists, with the sender taken from the store's peer, never from the push; the writer opens the file read-write without creating it, writes nothing on a store older than schema 5, and holds the lock for one short transaction. A `push_inbox` row is only shown, never treated as a stored message: it is not read by the app's own opener, the trust rules or search, and a trigger deletes it when the real `messages` row is written. Rows the server never confirms are deleted after a finished sync. `ct` and FCM response bodies are
never logged, and no session id rides in the push of a one-to-one chat (a group's `ct` starts with its group session's id, which the server knows). For a first (pre-key, `ot` 0) message the sender's id (`si`) and public identity key (`sk`) also ride beside `ct`, from the same SQL gate (preview full, live allowed non-bot sender device) and dropped together with `ct` when the message is over the byte budget. The phone uses them only when it has no stored session with that sender, only after a shape check, and refuses a key already stored for another person or an id other than the chat's peer; with a stored session it ignores them. The peek still builds the session on an in-memory copy and never saves. The key is public and FCM already sees the sender's name. An evil server could substitute its own key (the same trust as the first contact in the app); this is an accepted residual, fixed by the Step 7 security codes. The iPhone applies the same checks to `sk` and `si` (PushPeekCore.swift). After the process dies, Android fills the earlier lines of a chat notification again from the same store (push_inbox, else the stored message), in memory only, for the asked message ids of that chat and peer; no text is written anywhere else. What the phone shows when it
cannot open the text is one fallback text, identical on both platforms: "New
message" (Turkish "Yeni mesaj"); Android takes it from `notification_fallback`,
the iPhone extension sets it for every encrypted push (mutable-content is set for
them all; it is also set for every iPhone push of a chat with a direct_key (1:1 chats, and also system, admin and staff chats), so the extension can mark the message delivered, see "Extension delivery").

### Notifications of the other kinds and of groups

- A locked photo, video, voice note, file, place, contact, sticker, album or poll says the same words as a readable one, in the phone's language. The words are made on the phone from the opened envelope (`lib/features/chat/domain/notice_text.dart`, `rust/src/notice.rs`; both are checked against `test/fixtures/locked_notice_vectors.json`). The server's text stays "New message" for every kind.
- The small picture: the push carries the signed link to the locked `.t` object (see "Notification picture link"). The phone downloads the ciphertext and opens it in memory with the key inside the envelope. The opened picture is written only where a readable one's is, for as long. If anything fails, the words stay and there is no picture.
- `push_inbox.content` holds the opened envelope of a message that is not a text, in the same encrypted store and with the same life as the row, so the first frame shows a photo as a photo.
- Groups: a push with `ot` 2 names the sender (`si`). The phone opens it with a copy of the group session it holds, and only when that session belongs to this group and this sender and the message id inside is the push's; never in a chat it knows as one-to-one. The sender's and the group's name come from the push, as for a readable group.
- While the key of a group session waits for a phone (`app_private.group_key_shares`), that phone's own copy rides in the push (`gk`, `gt`), only when the sender handed it out. It is an Olm ciphertext for that phone. The phone opens it on a copy of its Olm session with the sender, with the first-message checks above, and stores neither: the app fetches the key itself. FCM and APNs see only ciphertext, and that a session is new.
- When all of it is over the byte budget, the picture link is left out first, then the group key, then `ct`.
- With any setting but "Name and message" none of these fields is in the push.

### Extension delivery (iPhone delivered tick)

When a push reaches an iPhone while the app is closed, the notification service extension tells the server the message was delivered (the sender's tick), as Android's background handler does. It calls the existing `mark_delivered` function, which already checks that the caller has app access and is a member of the chat and only writes the caller's own row.
- Where the token lives: the app writes a small keychain item `sis.push.delivery` (crypto access group, accessibility `first_unlock_this_device`) each time the session is saved. It holds only access_token, expires_at, user_id, the Supabase URL and the publishable key (URL and key come from the app's build configuration, not from any push). It never holds the refresh token, the user object or the email. The main session stays where it was (default group, unlocked only). Sign-out deletes the small item with the session.
- The extension only reads this item (never adds, updates or deletes it) and never refreshes the token, so the tick turns delivered only while the token is still valid (about an hour after the app last refreshed it; Android has the same limit).
- Pinned host: the call goes only to the URL stored in the item and only over https. Nothing about the destination comes from the push (the push's action_url is never used for it), so a holder of the push key cannot steer the token elsewhere. Redirects are refused, the call is ephemeral with a 5 s timeout, and nothing is logged.
- It is skipped for reactions, when the push's user_id is not the stored user, when the token is empty or expires within 30 s, or when the URL is not https or the key is empty. Every error is swallowed and the notification is delivered once regardless; the system's expiry cancels the call first.
- Server side: `notify-on-message` sets mutable-content for 1:1 iPhone pushes too. No new payload fields.

### Notification buttons (Mark as read, Reply)

A notification's buttons run where no Supabase session exists (the Android
background isolate, the iOS notification handler), so `notify-on-message`
signs a short-lived action token into the push and `notification-action`
(deployed `--no-verify-jwt`) is the only thing that accepts it.

- Token: `v1.<payload>.<signature>`, HMAC-SHA256 with `ACTION_TOKEN_SECRET`,
  an edge-function secret used for nothing else (made once by release.yml,
  never printed). Claims: user, conversation, sha256 of that device's push
  token, allowed actions, expiry (one hour). Rotating `ACTION_TOKEN_SECRET`
  is the intended revocation, but it voids every outstanding token only once
  the fallback below is removed. Until then `notification-action` also accepts
  tokens signed with the old key (the service-role key), so pushes sent
  before the rollout keep working; they expire within an hour. The fallback
  is removed in a follow-up change (tracked); until it is, a leaked or
  rotated `ACTION_TOKEN_SECRET` does not stop old-key tokens.
- `admin-apple` (deployed `--no-verify-jwt`) takes only calls that carry the
  header `x-admin-apple-secret`, compared in constant time with
  `ADMIN_APPLE_SECRET`; the dispatch trigger reads the same value from Vault
  (`apple_secret`). release.yml makes it new every release and never
  prints it.
- The function checks signature, expiry, that the token's conversation is the
  request's, and that the action is in the token. It then calls
  `notification_action(...)` (service role only), which acts as the member:
  it requires the device row bound to the member's active session (a replaced
  device is refused), repeats the `messages_send` checks (app access,
  membership, not the system chat) and marks the chat read through the
  existing `mark_read`.
- A failed tap posts the notification again with the same token and expiry;
  nothing renews them. On iPhone the failure note copies the push data, the
  token included.
- A reply carries a client-generated message id: the same id again is a
  success without a second message; a different body under a used id is 409.
- Rate limit: 20 actions per member per rolling minute (`P0429`, HTTP 429),
  kept in `app_private.notification_action_log` (RLS on, no policies).
- Who can read the push data: the token travels in the push, so FCM and APNs
  can read it, and so can any notification-listener app on the phone, which
  can then fire the buttons for up to an hour (the token names one member, one
  chat and one device, and dies when the device is replaced). The recipient's
  user id (UUID) is also in the push data now.
- A request over 20000 bytes or a reply over 4000 characters is refused (400)
  before the database; every refused ticket is 403, a missing token 400.
- Lock-screen Reply: decided 2026-10-06 (owner). Reply requires an unlocked phone on Android 12+ (the system enforces it, `setAuthenticationRequired`) and iOS. On Android 11 and older (API below 31) the system cannot enforce it, so a notification drawn natively (`InstantPush`) omits Reply whenever the phone has a secure lock (`KeyguardManager.isDeviceSecure`), locked or not; the check is made when the notification is drawn, so a lock set afterwards applies from the next one. Mark as read stays on every version. Limit: on those versions a phone with a PIN, pattern or password loses Reply in the shade too, because the app cannot tell when the phone locks; a phone with no secure lock (no PIN, pattern or password) keeps Reply below API 31. As a second guard, `NotificationActionReceiver` refuses a Reply on API below 31 while `KeyguardManager.isDeviceLocked` is true (nothing is sent, the "not sent" line shows; the same holds for `EncryptedReplyActivity` of a private chat, which shows the "not sent" line without the typed text and keeps nothing), which covers a notification drawn by an older build or before a lock was set (finding L1) (the screen-off and user-present broadcasts cannot be declared in the manifest, and a lock-screen-only version of the notification does not hold when the user shows all content on the lock screen). Native `InstantPush` is the only drawer of chat notifications on Android; the Dart handler only keeps the delivery receipt. Therefore, on Android 12+, Reply is behind the unlock for every push, high-priority ones included; there is no Dart-drawn Reply and no `sis.reply_offered` preference. The Android receiver draws on one background thread under `goAsync`, so pacing never blocks the main thread. iOS buttons are drawn by `AppDelegate.swift` (Reply carries `.authenticationRequired`); the Dart side adds no iOS buttons.

  Private (encrypted) chats (I2): the action token of a push into a private chat signs `mark_read` only (decided per chat from `conversations.encrypted_at`, not per message; a failed lookup counts as encrypted), because the notification Reply of a private chat never calls `notification-action`, and `notification_action` still refuses a plain reply into an encrypted chat (42501; a direct plain insert gets ENCR1 from the trigger). The phone also decides by its own private list, whatever the push or its token says. It is a different button: on Android `InstantPush.addEncryptedReply` offers Reply (the same Mark as read as a plain chat is added before it, from the push's token; no token, no button), with `setAuthenticationRequired(true)` and the same API-below-31 rule as above. Its `PendingIntent.getActivity` targets `EncryptedReplyActivity` by explicit component (`exported=false`, no UI, not in recents); only that intent is `FLAG_MUTABLE` (the system fills in the typed text). The activity reads the text, drops the intent (`setIntent(Intent())`, finish, noHistory), makes the message id at tap time, keeps `{id, chat, member, text}` in memory only (`EncryptedReplyInbox`, never disk, prefs or log, lost if the process dies) and opens SIS. On iPhone the `SIS_MESSAGE_LOCKED` category has the same Mark as read action as `SIS_MESSAGE` (handled by the same code, with the push's token; it sends no text) and a `UNTextInputNotificationAction` with `.authenticationRequired` and `.foreground`; `AppDelegate.swift` keeps the text in memory the same way. Dart then takes it (channel `sis/encrypted_reply`) and calls the normal send queue, which locks the text on the phone and never sends it plain when locking fails. A reply whose member is not the signed-in member is dropped. Nothing is ever encrypted in a receiver, an extension or a background isolate: an unsaved ratchet step would reuse a message key.

### Notification picture link

A photo or video push carries a signed link (600 s) to the small `.t` picture. It is a bearer link: whoever holds it can read that one picture until it expires, without an active session. This is an accepted exception to the active-session rule: the link goes only to recipients `push_targets` chose, is never logged, and deleting the message removes the `.t` object, which ends the link. Both phones fetch it only over https, only from the host of the push's own action link (our Supabase host), without following redirects, and only while a member is signed in (Android).

### Group name colour slot (finding L1)

Former members keep their colour slot, so the number of slots in use leaks how many members a group has had (up to ten). Low risk, accepted.

### Delivery marks

Delivery marks (`conversation_members.delivered_at`, `read_marks().delivered_at`,
Realtime `delivered:<conversation>`) are shown to the other current members
whatever the member's read-receipt or last-seen settings, by product decision
(as WhatsApp does). So that they cannot reveal read or online times, the stored
and broadcast position is always the `created_at` of a real message, never a
clock reading or the moment of a read, and it only moves forward when a newer
message is reached; a departed member's position never moves. Accepted
residual: the moment an advance happens is visible live, so other members can
roughly tell when a member's device received a message. This must not be
widened: no path may write a clock time into `delivered_at` or broadcast one on
`delivered:`.

### Admin Panels phone notification (sealed note)

When the computer's bridge account has a short status line for the owner, the owner's phone gets a push. The line is sealed on the computer with the existing admin-view key pair. The sender is the computer's private key and the recipient is the phone's public key. The new direction label is `note`, and the HKDF info and AAD carry `note`. Each note is one block of exactly 1073 bytes, and the plaintext is at most 1020 bytes. Only the phone's pinned computer key can open it. Google, Apple and our server never see the line, its kind or the conversation id.

The server path is `public.admin_view_bridge_notify(kind, epoch, n, body)`. It is a security definer function with an empty `search_path`. Only the bridge account can call it; anyone else gets 42501 from `is_admin_view_bridge()`. The function checks that `kind` is in `app_private.admin_note_kinds`, that `body` is exactly 1073 bytes, that `n` is above the last stored counter and at most 1,000,000 above it, and that `epoch` equals the keys row with `owner_uid` set. It allows 12 calls per rolling hour (RLMT1) and stores the sealed bytes in `app_private.admin_view_notes`, which has RLS on and no grants.

A trigger sends only the row id to `notify-on-message` over `pg_net`, using the Vault URL. No new secret is added, and the request carries no authority.

The function calls `public.admin_note_targets(id)`, which is granted to `service_role` only. It claims the note once, only within 2 minutes of creation. It returns a target only for the owner's live device: a bound device token, a session still in `active_sessions` and `auth.sessions`, allowlisted, still the owner, not the bridge account, notifications enabled, and an unchanged epoch. A forged call can at most trigger a push that was due anyway, once. The answer is always the same empty 204.

Android gets a data-only high-priority push with `kind`, `user_id`, `e`, `n` and `ct`. It uses the collapse key `sis-admin` and a TTL per kind (status: 6 h), with no notification block. iPhone gets only generic words in the title and body, with no `ct` and no keychain change.

The phone opens the line with a short headless engine, `adminNotePeekMain`. It works in memory only, is read-only, and never writes the admin key store. It refuses an epoch below the pinned or last-down epoch, and drops any (epoch, n) not above the stored high-water mark in `sis.admin_note_seen`; only a note that opens raises that mark, so a failed attempt does not block a retry. It shows generic words if the sealed time is more than 24 h old or 10 minutes in the future, or if anything fails. The notification is private on the lock screen, and the phone's own lock-screen setting decides.

Logging is limited. The function logs only counts (`admin note sent X of Y`). The trigger warning text is fixed. The phone logs only fixed reason codes; the code of a note that did not open also goes to `app_private.push_receipts` with the push time and priorities, never the line, a key or the sealed bytes.

Accepted leftovers: Google, Apple and our server can see the timing and fixed size of a note. Our server learns the kind name `status` and the owner's user id, which is already in every push. A stolen bridge session can send at most 12 pushes an hour and cannot make the phone show any text, because it lacks the computer private key. Ending the bridge session or removing the `admin_view_bridge` row stops it. Data-only high-priority delivery in the background is not verified on Huawei/microG.

The computer's sign of life: the phone takes only an age (`computer_age_s`) from `admin_view_state` of the computer's own server on the direct road, never from our server; unknown is never shown as gone. 

The direct road while our server is silent: silent means no answer, a 5xx, a 408 or a 429. A replaced session or removed access is not noticed while our server is silent, at most until the token expires. Any refusal, also one that arrives late, ends the direct road and drops the remembered link (an expired sign-in is renewed once first), and so does signing out. While silent, the phone tries the computer's own server with the last linked answer of the same app run (before the first one it does not try), and uses it only after the same three checks as ever: key epoch, the phone's own key, the pinned computer key. The only authority then is the phone's token for the computer's own server. It lives 24 hours and is renewed every 4; the phone can fetch a new one only through our server, so without it the road ends when the token does. A new link or an unlink ends it as soon as the computer knows of it: the computer replaces or clears the keys on its own server and retires older phone tokens.

Accepted residual (admin files, Low): Save to Downloads makes a plaintext copy that the SIS wipe does not remove (the owner asked for it, Q-M-00543). On Android 10 apps with storage-read permission can read it; on Android 11 and newer only apps with all-files access can.

### Secrets

No secrets in the app or repository. Service-role keys and signing material
exist only in GitHub Actions secrets and in the maintainer's offline backup.
The release reaches the production database only through `SUPABASE_ACCESS_TOKEN`
(scoped to the SIS project, Database read-write, environment `play-internal`):
the Supabase CLI mints a short-lived `cli_login_*` role with it and switches to
`postgres`. That token is the one database credential; no database password is
stored.
The token reaches two jobs of the release workflow. Job `old_app` holds it for one short step that only reads `app_config.min_supported_build`; the long replay step has no production secret. Job `publish` (and `raise_own`, which waits for the iOS build) writes `app_config.min_supported_build` automatically: upward only (`... and min_supported_build < N`), never above this release's build, with a digit-checked value.

Nothing the app stores on the phone (session, waiting notification previews, the message store)
leaves it through Android backup or device-to-device transfer: both are
excluded in `android/app/src/main/res/xml/` (see DECISIONS 2026-09-24, one
SIS notification). A previous member's notifications are cleared on every
session end the app itself observes, including a cold start onto sign-in or
"not allowed". The server only stops pushes to a session it knows has ended;
it cannot know about one that ended only locally, so the phone is the last
line: it draws nothing without a stored owner, and drops a push addressed to
someone other than the stored owner, even one the server computed correctly
before a handover (see DECISIONS 2026-09-25).

**Stored chat list and last confirmed session (v0.24.0, revised 0.30.15, store moved 2026-10-17).**
The last conversation list the member saw is kept in the `conversations` table
of the encrypted message store (see "On-phone message store" below). It holds
each conversation's id, title, the other person's id, name, tag and picture
path (never an email), the one-line last-message preview and its time, sender
id, unread count and left-group flag. This is personal data. The store is
stamped with the owner's user id; a store that does not match the reading
account is deleted rather than used, and the list is only read for the account
that owns the store. Until 2026-10-17 the list was a plain file,
`chat_list.json`, with the previews in it. The name lives on as the push feed
described below, without any message text. At every launch the app keeps that
file only if it is a valid new feed (version 1, every message field empty) and
deletes anything else, so an old file with previews is gone after the first
start. Drafts (table drafts) and queued unsent messages (table send_queue) are
kept in the same encrypted store.

Since 0.30.15 the list is no longer held back until the server has confirmed
the session. A second file, `last_session.json` (the marker), sits in the app support directory:
the user id, the `session_id` claim of the access token, the member (id, name,
tag, picture path; never the email), whether the first-run screen was
finished, and `confirmedAt`. It never holds a token. A cold start shows Home
and the stored list from the marker and the store at once, with no network call before
the first list frame, only when all of these hold: a saved session exists, the
marker's user id is the signed-in user, its session id is the current
token's `session_id`, the member had finished first run, and `confirmedAt` is
at most 14 days old. Otherwise -- a fresh sign-in, another account (which also
deletes the marker), a new session id, an older marker (kept until the next
confirmation overwrites it) -- the gated path runs as before and nothing is
shown until the server answers.

Behind the stored list the app asks `activate_session_status()`. `'active'`: confirmed,
and `confirmedAt` moves (only a server `'active'` ever moves it). `'replaced'`
(another device holds the session) or `'not_allowed'` (taken off the allowlist;
with a stored marker the plain "no access" screen, without one the Denied
screen): the screen is assigned in the same
frame, every open page is closed (a chat opened from a notification in the
unconfirmed window never stays on top of it), then the marker, the message store
with its key, the push feed file and the photo cache are wiped. A refresh token the server rejects: signed out
and wiped. A network error, a timeout or a non-retryable server error: the
list stays, a small notice shows, the app retries after 2 s, 4 s ... capped at
60 s and again when the app returns to the foreground; it never confirms and
never clears on a failure. A session end the app observes (sign-out, "not
allowed", a cold start onto sign-in) erases the marker, the store with its key and the feed file.

RLS stays the authority. While unconfirmed nothing the server would refuse is
granted: reads of a revoked member return no rows, `messages_send` and
`register_device_token` refuse them. Sends made meanwhile are queued like any
optimistic send; a refusal (42501) is not retried, and Denied drops the queue
and the drafts. Accepted residual risk: a member revoked while this phone is
offline sees the stored list (and nothing newer) until the phone reaches the
server or the 14 days end. The marker and the feed file are in the app's private directory,
encrypted with the phone, and excluded from backup (the store is covered below): on Android by
`allowBackup="false"` plus the data-extraction rules, on iOS by
`NSURLIsExcludedFromBackupKey` set on Application Support at launch (new in
0.30.15; before it these files could be in iCloud and iTunes backups on iOS).
Low note: the iOS Keychain session survives an uninstall.

### On-phone message store (Private Chats step 1)

Since 2026-10-17 each phone keeps a copy of the member's chats: text and
metadata only, never media, never a message still being sent. The server stays
the truth (DECISIONS 2026-10-17).

- **Encrypted file.** One file, `sis_store.sqlite` (with `-wal`, `-shm` and
  `-journal` beside it), made by drift on SQLite3 Multiple Ciphers. The key is
  set with `PRAGMA key` on every connection. A plain SQLite would ignore that
  and store everything unencrypted, so the app refuses to run if the cipher
  build is not loaded.
- **Where the key lives.** 32 random bytes (64 hex characters) from
  `Random.secure`, made once and kept in the platform secure storage
  (`flutter_secure_storage`: Android Keystore, iOS Keychain) as `sis.store.key`.
  On iOS it is `first_unlock_this_device`: a backup carries it locked to this
  phone's hardware, so it is restored only onto the same phone. Every erase
  deletes it.
- **Storage errors never erase keys.** On Android the secure storages use `resetOnError: false`, so a storage read error throws and never deletes or remakes a key, and the plugin's `deleteAll` door stays shut. A thrown session read stops the start on the start-up failure screen; it is never read as "signed out", so no session-end wipe runs (DECISIONS.md 2026-11-09). Known limit: plugin issue 1298.
- **Where the file lives.** Android: the app support directory (never the cache,
  which the OS may clear). iOS: the App Group container `group.com.esd.sis`, so
  a notification extension can reach it later; the app support directory if the
  container is unavailable. One function in `data/store/store_location.dart`
  decides.
- **Backup is off.** Android: `allowBackup="false"` plus the extraction rules.
  iOS: the exclude-from-backup flag is set on Application Support only, not on
  the App Group container. There the protection is the key: it is this-device-only,
  so the file is readable again only when restored onto the same phone (same
  owner; `activate_session` still decides). On any other phone a restored file
  cannot be opened; the app deletes it and starts empty.
- **Owner check on open.** The file holds the owner's user id (`meta.owner_id`).
  It is written when missing. A different owner, a wrong key or a corrupt file
  makes the app delete the files and start again from nothing. An open that began
  before an erase deletes the files and the key it just made, and fails.
- **Erasure on SignedOut, Denied and Replaced.** One routine, in this order:
  clear the chat-list snapshot (the push feed file first, then the list
  tables), then `store.clear()`, then clear the snapshot a second time, then
  invalidate `messageStoreProvider`. The second clear catches a list save that
  finished before `store.clear()` and rewrote the feed. It must run before the
  invalidate: after it, a fresh store would re-create the database.
- **Process-wide erase counter.** Every `clear()` on any store instance raises
  one static counter. An instance whose work began before a raise closes itself
  and refuses to serve or write. `clear()` waits for the work already running,
  closes the database, then deletes the files and the key. A closed store
  refuses every write.
- **Push feed.** `chat_list.json` in the app support directory exists only for
  the Android push code, which reads picture paths from it. `lastMessage`,
  `lastMessageAt` and `lastSenderId` are always null: it never holds message
  text. A chat with nothing unread also carries `readAt`, the time of its newest
  message, so a push for a message already read is not shown. `readAt` is
  written only when that newest message is another member's. The Android
  receiver keeps the ids (ids only) of the last 200 messages it drew, so a
  repeated push is dropped; that list is removed at sign-out and when another
  member signs in, like the receipts and the inbox.
  It is written to a `.part` file and renamed. A static epoch in the
  writer is raised by every clear. A list save captures the epoch at the start
  of `save()` and writes the feed only if the database took the list and the
  epoch has not changed; the writer checks the epoch again around its rename.
- **The SQLite finding (case A and case B).** Case A: a save queued behind other
  work starts writing after the file was unlinked; SQLite refuses the write and
  no feed is written. Case B: the save's first write landed before the unlink and
  its commit succeeds into the unlinked file after the whole erase. Only the
  epoch captured at the start of `save()` stops the feed write there. Rows
  committed into the unlinked file are harmless: no file remains.
- **Sync stops on a change of account.** `StoreSyncController` (catch-up and
  history fill) checks a halt before every write to the store: after each server
  read and before the write, and before it saves the cursor. It halts when the
  account changed, the store instance is no longer the current one, or a new run
  was asked. It keeps the instance it started with, and a closed instance
  refuses writes, so a late write cannot reach another account's store.
- **Server side.** Migration `20261028120000_messages_updated_at.sql` adds
  `messages.updated_at`, set by a `BEFORE INSERT OR UPDATE` trigger to
  `clock_timestamp()` on every write. A client value is ignored, and the column
  has no insert or update grant. The trigger function is in `app_private` with
  `search_path ''` and no execute right for `public`, `anon` or `authenticated`.
  There are no new grants and RLS is unchanged. `changesSince`, `newestChange`
  and `messagesBefore` use the member's own client through PostgREST (no service
  key, no RPC), so they read only the rows `messages_read` allows. A non-member
  gets nothing.
- **Accepted residuals.**
  - The change feed is blind to hide-for-me (a separate table), hard-deleted
    rows and chats removed from the list. Those leave the phone at the next
    list purge or reconcile of that chat's page. A chat deleted on this phone
    leaves it sooner (below).
  - A halt in the middle of one page write (between removing the stale rows and
    writing the new ones) is not covered; the closed old store refuses the write.
  - A chat delete on this phone erases the chat's stored rows, and drops the
    newest page kept in memory, when the server accepts it (after the 5 s undo);
    a refused delete erases nothing. A message that lands while the request is
    still out is erased from the phone with the rest; messages from before the
    server's hide time stay hidden, later ones come back. The mark `held:<chat id>` stays, and so does `chat_deleted:<chat id>` (an id and
    a counter, no text) until the store is erased: a page asked before the
    delete is not saved after it.
  - A message still waiting to be sent stays on the waiting list through a chat
    delete, done or refused, until the server takes it, or the server or the
    phone refuses it. For a one-to-one chat no longer on the chat list the app asks the server for the
    other member, and the message, of any kind, leaves locked or not at all: if that member has
    no keys it is refused, whether or not the chat is marked `held:<chat id>`.
  - The same erase, also for a chat the list drops, takes the chat's read marks,
    opened reaction emojis, downloaded files and cached photos.
  - One removed message (delete for me, delete for everyone by anyone, vanished,
    or a row the server no longer returns) loses its downloaded files and cached
    photos by the same note, written in the transaction that removes it.
  - For both: a file that another stored message still uses stays. An erase the
    app did not finish, or a file it could not delete, is tried again at the next
    start. A photo download that ends after the removal is dropped. Not erased:
    messages still waiting to be sent and their files, and what the member saved
    outside the app's own folders.
  - Not erased yet: a deleted group's own picture, files of a message the store
    never held, and files of messages removed by an app version without this
    note, stay until sign-out. The small picture of an Android photo or video
    notification goes with its message by the same note; after a delete that
    comes while SIS is closed it stays until SIS runs and learns of it, and for
    a message the store never held, until a later picture notification cleans
    it, or until sign-out. A download that ends at the moment of a sign-out, or a document
    download that starts after the delete, can leave its file until the next
    sign-out.
  - If the lookup of the app folders fails once at sign-out, the paths of the
    waiting files are written to `queue_erase.json` beside the database, in
    clear text with their file names. It stays until the next sign-in, when the
    send queue loads and deletes the files. A half-written `queue_erase.json.part`
    is deleted when the send queue next loads.
  - App start, resume, sign-in and a rejoin of the live connection start a
    catch-up.
  - An answer to a server read is saved only to the store that was open when it
    was asked, and is dropped if the member changed meanwhile. The answer to an
    own edit, forward or photo is held to this too, and is dropped when the chat
    was deleted meanwhile. It is still saved when the delete mark cannot be read,
    because it may be the only copy of the text.
  - A live row written between a page read and its commit can be deleted by the
    reconcile; the next catch-up pass adds it again.
  - Members can see when a message last changed (an edit or a deletion). They
    already see that moment over Realtime.
  - A rare X to Y to sign-out to Z race can wipe the local cache; the network
    refills it.
  - If two deletes of the feed's `.part` file both fail, the file can stay. It
    holds no message text and is never read.

**Accepted risk: CI secrets and pushed branches.** Any branch pushed to
this repository runs its own workflow files and can reach every repository
secret, including the Admin App Store Connect key. Accepted while the owner
is the only collaborator. If collaborators are added, move
`APP_STORE_CONNECT_API_KEY` into a protected-branch environment used only by
the two release jobs that need it (`ios` and `distribute`), and give the
pull-request signing proof a separate key or drop it. The Admin key is
kept for `distribute` (TestFlight groups and beta review) and for the
one-off `ios-signing-bootstrap.yml` (creates the distribution certificate); the
`ios` job only reads the certificate and profile.

**Accepted risk: a long-lived iOS signing key in repository secrets** (decided
2026-10-01, `docs/DECISIONS.md`). Every build is signed with one Apple
Distribution certificate whose private key is the secret `IOS_DISTRIBUTION_KEY`,
valid for a year. Same trust model as `ANDROID_UPLOAD_KEYSTORE_BASE64`: any
pushed branch can read it, so a branch author can sign a build as this team
until the certificate is revoked. Unlike the Android keystore, which only the
release after a merge receives, this key is also handed to every same-repository
pull request's `iOS signed build`, which runs that branch's own workflow file. The key was previously minted per run, but
the same branch author could always mint a fresh certificate with the App Store
Connect key, so the added exposure is that a stolen key stays usable for the
rest of the certificate's year instead of one job. A signed build still has to
get past App Store Connect (bundle ID, team, TestFlight review) to reach a
tester. Mitigations:
the key is written to the runner with mode 600 only in the `ios` job and
removed at the end, never printed, and the bootstrap workflow never sees it
(it receives only a CSR). When collaborators are added, move
`IOS_DISTRIBUTION_KEY` into a protected-branch environment together with the
App Store Connect key. Compromise or a lost key: revoke the certificate in App
Store Connect and run the bootstrap again (DELIVERY.md, Certificate lifecycle);
builds it signed that are still in review fail. Leftover certificates
no longer accumulate: runs create none; the three-slot limit is used by the
one certificate (plus one during a rotation). Rotate the key in App Store Connect (Users and Access, Integrations)
when a collaborator leaves or a dependency is suspected compromised.

### Key directory (Private Chats step 3)

- Tables `app_private.olm_devices`, `olm_one_time_keys`, `olm_claims`: all rights revoked from public, anon and authenticated; RLS enabled with no policy; not in the `supabase_realtime` publication. Only three security-definer RPCs (search_path '') touch them: `publish_olm_keys`, `claim_olm_keys`, `olm_key_status`; anon cannot execute them.
- `publish_olm_keys`: the owner is auth.uid() (no user parameter); needs has_app_access (the active session still exists in auth.sessions); bots are refused (42501); 30 calls an hour (RLMT1, tag_lookups kind olm_publish). Inputs are checked and a bad one gives 22023 'invalid request' without echoing input: 43-character base64 keys, 86-character signature, identity key differs from signing key, no duplicate or null keys, fallback differs from every one-time key, at most 100 per call and 100 free in total. A phone is the same device only when identity key AND signing key both match; otherwise all old one-time keys are deleted and the device row replaced (this is how the one-active-phone rule drops old keys). For the same device a re-publish is idempotent and rebinds session_id.
- `claim_olm_keys` (for members of a common group of people the hourly limit is 1000, counted apart): the caller needs access and is no bot; the target must be allowlisted (is_allowed), reachable (can_reach) and not the caller; every refusal is the same 42501. An advisory lock per caller; every call that passed the gates is counted: 60 an hour per caller and 5 an hour per caller and target (RLMT1). A claimed key gets claimed_at set and stays as a tombstone (never deleted), so a re-publish cannot hand it out twice; claiming uses FOR UPDATE SKIP LOCKED. An empty pool returns the fallback key (reusable; fallback_used is set). Nothing is returned unless the device row's session_id is the target's active session and that session still exists in auth.sessions.
- Self-signature: each phone signs `sis-olm-v1|<user_id>|<identity_key>|<signing_key>` with its Ed25519 key; the server stores it, claim returns it, and the claiming phone verifies it before opening any session (claimVerified; a failure is DeviceKeysFailure). Step 7 security codes must cover the Ed25519 key; with the signature it also binds the Curve25519 key.
- Known limits: the server could swap one-time or fallback keys (messages then fail; nothing becomes readable); a member can drain another's pool (5 an hour per target), so first messages use the fallback key and lose some forward secrecy, and top-up at app start and resume repairs it; a signed-out target (no live session) gives 42501 and a signed-in target with no keys gives an empty result; refusals roll back so they are not rate-counted (accepted: a reachable member can learn whether the target is signed in); tombstones are pruned after a year.
- On the phone: the account is an encrypted vodozemac pickle in the encrypted on-phone store (meta row `olm_account`); its 32-byte key is in secure storage as `sis.olm.pickle.key` (this device only) and is deleted with the store key at sign-out. The pickle is saved before publishing and again after marking published; a failed publish is retried (idempotent). No pickle but a server row bound to this same session (olm_key_status same_session) means identity lost (KeysIdentityLost): never a silent new account; a row bound to another session (sign-out and sign-in, new phone) gets a new account and a publish. Pickles, keys and engine errors are never logged or shown.
- The engine keeps the previous fallback key on rotation (late first messages still decrypt); this step never forgets it.

### Encrypted one-to-one text (Private Chats step 4a)

- A one-to-one text between two human members is locked (Olm) on the sender's phone and opened only on the receiver's phone. The server, Supabase, Google and Apple see ciphertext, never the text. Metadata (who, when, size, type) stays visible.
- A locked message is a messages row with `ciphertext` and `olm_type` set and `body` fixed to the placeholder `🔒 Encrypted message`. A CHECK forces link_preview, poll, contact, photo group, sticker, location and every attachment column to be empty on such a row, except `attachment_path`, which may only be `<chat id>/<message id>.bin`.
- Only a direct human chat or a group of people can hold ciphertext; bots never send it. Server search never matches ciphertext rows (search runs on the phone).
- No downgrade after the first locked message: once a conversation has held one (`conversations.encrypted_at`, kept after deletes), the server refuses a plain insert into it, and `notification_action` refuses a reply into it.
- First-message gap: the first message of a chat is sent in plain text when the peer has published no keys (the key lookup returns nothing). A server that withholds the peer's keys can cause this. A lookup error blocks the send. A chat that has been private on this phone (meta `held:<conv>`, written when a locked text is received, when this phone locks anything to send, and in the same database transaction as an opened received text that the app saves to its message store, so a killed app cannot keep the text and lose the mark) does not send anything from the app in plain text; a locked group has the second mark `held:every:<conv>`, and a private chat is never taken for a group or a group for a private chat. When the server's answer would allow it (the chat has a title, the peer has no keys; the chat list is read again once first), the phone refuses it the way the server does and a queued text goes back into the typing box; when the mark cannot be read, a queued text waits and is tried again, and an edit, a forward or a reaction fails; saved locked bytes are sent before any such question. A reply typed in the phone's own notification never posts plain for a chat on the phone's private list (ids only, no name or text; written by the app from the marks and by the notification code when it really opens a locked text or reaction, whatever the push says about a group; emptied at sign-out and for another member; on the iPhone the app asks the list the notification side writes, and if it cannot be asked or read nothing is sent): the notification gets the private Reply, and a tap on one already drawn only shows the "not sent" line with the typed text: the text is not kept and is never sent later. Before the app queues such a reply for a listed chat without a mark it writes the mark; if that fails nothing is sent and the text goes back to the typing box. When a notification is drawn, a missing or unreadable list, or one the notification code created itself and the app has not yet rewritten (it carries an "incomplete" mark), counts every chat, groups too, as private (a direct Reply becomes the private one; a group push that would get no Reply button still gets none); for a notification already on screen a missing or incomplete list changes nothing. On the iPhone this rule at drawing holds only for a push that runs the notification extension: a group text without a picture, or a push the server sends without that flag, keeps the Reply the server chose, and then only a chat whose id is on the list is refused at the tap. A notification for a chat the phone does not know can still get the direct Reply, because the list is matched against the chat id the push carries; closing this is a later job. The mark this phone writes for its own locked send, and the one the notification code writes, holds a far-future time, never the phone's clock, until the app reads a locked text of that chat. The mark can still be missing in four cases: for an own sent text or reaction a mark that cannot be written does not stop the save; texts saved before this rule leave it only when a locked text of that chat is read again; a private text that the notification code shows but does not save leaves none (the store is busy or has an old schema, the push time runs out, the write fails, the push names another chat, the message id is already stored, the chat's stored row does not name the sender of a one-to-one text as its partner, or, on Android, the chat's row appears between the read and the write; a chat that has no row on the phone yet does get the mark, without a saved text, when the notification code opens its first-contact message); and a received locked text that was never opened leaves none when its own mark write failed and the app was closed before the repeat. The mark is per phone, so a new or signed-out phone, or one whose damaged store was rebuilt, starts without it until it has seen a locked text. A verified security code does not cover the first message. There is no "not encrypted" label yet (step 9).
- A locked chat stays locked on the phone too: once this phone holds a session with the peer, a locked text of the chat, a verified mark or a recorded key change, "no keys" from the server means the text, edit, forward or reaction is not sent (`PeerKeysMissingFailure`), whatever the server says. A phone that cannot read its store sends nothing.
- New keys of a verified person: nothing is locked for them until the member decides (meta `keywait:<peer>`). The change is recorded, the mark goes, the text stays in the writing box, and the security code page shows the code of the new keys with "Matches" and "Send without checking". A message arriving from the new phone does not lift the wait. A person never marked verified keeps the older rule: the text goes to the new keys and the chat shows the change.
- Security codes (step 7): each one-to-one chat has a 60-digit code and a QR code, built on the phone from both members' identity keys (Curve25519 from the live session row, Ed25519 only when its signature checks and it matches that session; no session, no code). "Matches" marks the person verified on this phone only (meta `verified:<peer>`, stored with both keys); any key change clears it and adds a "security code changed" line in the chat. One device per user in v1: a new phone means a new code.
- Phone-side checks against a malicious server: an opened text is never shown under a different sender than the one it was stored with; an identity key already bound to another user is refused; the notification name comes from the phone's own chat copy when it has one; once a chat has held a locked text (meta `held:<conv>`), a later plain text is shown locked, whoever it names as its sender, and the chat list shows only what this phone opened. In a group a later plain message of any kind is. In a one-to-one chat the other kinds (photo, file, poll, contact, place, sticker) are flagged from the moment this phone opened a message that names its chat (meta `kinds:<conv>`), which only an app that locks every kind writes; before that an older app may still send them readable. The phone remembers who a one-to-one chat is with (meta `with:<conv>`): it locks nothing for, and opens nothing from, anybody else there, whatever the server's list says. Where a sent message went is taken from the request, not from the answer. The check trusts the server's dates. While the mark of a one-to-one chat holds only the far-future time, a later plain text is shown as the peer's when it comes in a page and lies outside the range of the chat that the phone already holds.
- Plain: every kind in chats that are not locked (bot, system and admin chats, groups that are not locked, a person with no published keys). The link-card picture is not uploaded in a locked chat.
- Reactions in a locked chat: the emoji is locked the same way (Olm, a versioned envelope bound to the message id and the reactor's user id, padded to one fixed length of 192 bytes; an emoji over 64 bytes is refused on the phone) and stored as message_reactions.ciphertext / olm_type through set_reaction_encrypted (same gate as a locked message: direct human chat, no bot, every member with live keys; the first locked reaction also sets encrypted_at). set_reaction refuses a plain emoji once the chat is locked; a clear still works. A reaction is never sent plain when locking fails. The server sees who reacted to which message, when, and set versus cleared, never the emoji. Opened reactions are kept once in the encrypted on-phone store (reaction_plains); an unreadable one is hidden. Reactions are not queued: a failed one is rolled back and locked afresh on the next tap (a network retry inside one tap reuses the same bytes). A reaction push goes only to the message author, and only to a device whose build sets `reaction_push` (register_device_token): the reactor and the author are current members, the reactor is an allowed human (bot reactions send nothing), the author is allowed, has notifications on, has not archived the chat and has not muted the chat or the reactor, and the chat is not a system chat; never your own reaction. set_reaction and set_reaction_encrypted call notify_reaction only when the emoji or ciphertext changed (a retry or a clear sends nothing); the call is queued inside the RPC transaction and never fails it. The edge function receives only the two ids and claims each reaction once through reaction_push_log (RLS on, no policies, no client grants) within a 2-minute window, with limits under an advisory lock: under 3 per message and reactor in 10 minutes, and under 10 in 10 minutes and 30 in 60 minutes per reactor and recipient. The server sends the emoji and a 60-character quote only with preview full in a chat that is not locked; in a locked chat it never sends emoji, quote or kind, only ct/ot for the phone to open in memory (never stored by the peek), and the phone checks that the reactor is the chat peer and the envelope. Accepted residual: the edge endpoint is public (as for messages), so someone who knows a message id and a reactor id can trigger one extra push within 2 minutes after a same-emoji retry or a relock, which also set updated_at; the push goes to a co-member, L1/L2 cap it, and the ids are internal.
- Old plain reactions: the migration clears plain emoji made at or after encrypted_at in locked chats; reactions from before encrypted_at stay (sent before encryption). The member's own old plain reactions are re-locked on the phone, up to 100 each time the chat is opened (relock_reaction: only a reaction that is still plain is replaced, so a newer change or a removal is never undone); other people's old plain reactions stay until their own phone re-locks them. A peer's locked reaction is opened only after a complete message catch-up that began after it was read, so it normally cannot use up the Olm chain before that person's older messages. Rare gap: a peer who queues more than 40 messages while offline and reacts before that queue is sent can still make a reaction open first. Supabase backups and point-in-time recovery keep the old plain values until they expire.
- The send queue lives in the encrypted on-phone store, with the ciphertext of a locked text, so a retry sends the same bytes.
- Notifications: the push carries `encrypted: true`; the fallback text is "New message" (Turkish "Yeni mesaj") on both platforms, with the sender's name; the server push body for any `ciphertext` row is the fixed text 'New message'. Every chat notification follows the phone's lock-screen setting: Android marks it private with a public version showing only "SIS" and the fallback text, the iPhone uses `hiddenPreviewsBodyPlaceholder`. Mark as read and Reply are offered (owner 2026-11-17) (see "Notification buttons", I2).
- Notification residue (M5): once the real text is shown it is in the system's hands. Android: a notification listener app, a watch or other wearable, and the notification history (Android 11+) can read or keep it; the lock screen shows only the locked public version (`setPublicVersion`) unless the member chose to show all content, and the app itself writes the text only to memory (never `PushInbox` or SharedPreferences). iPhone: delivered notifications keep the text in the system's notification store until dismissed or cleared by reading the chat, and an Apple Watch or a connected device mirrors it. The member's "Name and message" setting is the switch: any other setting keeps the text out of the push, so none of this applies.
- iPhone: the push carries category `SIS_MESSAGE_LOCKED` (a foreground Reply only).
- On the phone, an opened text is stored once. The store's upsert is one atomic statement, so a live row never replaces a deleted one. A hidden or vanished message is dropped from the opener's waiting list, so it cannot come back.

### Every other kind in a one-to-one chat (Private Chats step 6)

- Photos, videos, voice notes, files, places, contacts and stickers are locked like a text. What the message is, its name, type, length, caption, album, small preview, place and the key of its file are inside the Olm ciphertext (envelope version 2, bound to the message id). The server sees that a message has a file, the file's size, and nothing about its content.
- Files: a new random 32-byte key for each message, never reused for another one; a forwarded file gets a new key. RustCrypto `aead-stream` (STREAM) over XChaCha20-Poly1305 in 64 KiB chunks (`rust/src/api/chat_file_crypto.rs`). A cut, reordered, changed or swapped file does not open and leaves nothing behind. The small copy (`.s`) and the notification picture or video cover (`.t`) are locked with the same key under their own label, so one cannot be served as another.
- The path of a locked message's file is always worked out from its chat and message id, never read from the row, so a message cannot show another one's photo.
- A message waiting to be sent remembers which phone it was locked for. If the other member has a new phone by then, it is locked again for that one.
- An edited message says inside when it was written. An older version never takes the place of a newer one this phone has read. Edits from released versions do not say it.
- The key never leaves the phone readable: it is inside the ciphertext and in the encrypted on-phone store, never in a path, a link, a cache name or a log.
- The message is locked first, then the locked file is uploaded, then the row is inserted. A failure at any step sends nothing readable.
- `olm_devices.lock_level` says what a phone's app can open (1 texts and reactions, 2 every kind). The app sets it after publishing keys; a new session or new keys put it back to 1. A sender does not send another kind to a phone at level 1 (`PeerAppOldFailure`): an older app could open the message once, not show it, and lose it. The level comes from the server: a false low one stops the send, it never makes it plain.
- The server refuses a plain photo, file, place, contact, poll or sticker into a locked chat from a phone at level 2. Older apps keep sending as before until they are updated.
- Stickers: the picture of a member's own sticker travels as the message's locked file, and the phone draws it from there. The sender's sticker id is inside the ciphertext, and the receiving phone never asks the server for it. Adding such a sticker to the favourites or an album makes a new sticker of that member's own in the `stickers` bucket: like every sticker there, the server can read that picture. By comparing pictures it could tell that two members have the same one, but not from which message it came.
- Sticker album cards: the card is locked, with the album's name in it. An album itself stays readable to the server, as before. So that the other member can open it, the owner's phone calls `open_sticker_album(album, chat)` just before the card is sent. It stores the pair in `app_private.sticker_album_grants` (no message id, no time), only for the caller's own album and a chat that can be locked, and `album_shared_to_me` counts it for current members of that chat. Everyone else is refused as before. The server learns that this album was opened to this chat, can guess from the moment of the call which locked row is the card, and sees when the other member opens or adds the album. `close_sticker_album` takes it back when the last card of the album known to the owner's phone is deleted for everyone; what was already added stays.
- Locked polls: the question, the options and the settings travel inside the locked message; the server stores no `polls` row and does not know that the message is a poll. Everything a member says about it is one ballot: a vote, a change, a retraction (no choice) or the closing, locked like a reaction, bound inside to the message id and the voter's user id, numbered, and padded to one fixed length of 192 bytes. `locked_poll_votes` holds one row per member and message, written only by `set_poll_vote_encrypted` (same gate as a locked message) and removed with the message.
- Phone-side checks: a ballot with a lower number than the one already kept is ignored; in a chat of two only the poll's sender and the other member count; a closing is believed only from the poll's sender and is final. In a chat of two it carries the other member's vote as the sender counted it, so both phones show one result, and a peer's ballot is opened once, after a complete message catch-up that began after they were read, and kept with the member's own in the encrypted on-phone store (`poll_ballots`); the poll is shown from there. Ballots are not in the backup.
- Locked polls in a group: a ballot is locked with the voter's own group session, like a group message, and the server applies the same key checks to it. Only the ballot of somebody who is in the group when the phone takes it in counts, so an account outside it cannot vote unseen; one taken in before its member left stays. A group opens ballots and reactions with group keys only. The closing carries the totals as the poll's sender counted them, and every phone shows those as the final result. A ballot whose key is not on the phone waits for it.
- The server sees who sent a ballot for which locked message and when, never what it says or which of the four it is. In a chat of two a vote needs level 2 on the other phone, as the poll does.
- Known limits: a plain poll from before the chat was locked, or from an older app, keeps its plain votes; a message from before this step stays as it was sent; a file's size stays visible.

### Groups (Private Chats step 7)

- A group of people is locked once the app on every member's signed-in phone can open group messages (`lock_level` 3). From its first locked message (`encrypted_at`) the server takes nothing readable into it, of any kind and from any app, and no bot can join it. Groups with a bot, the system chat, the staff chat and the admin chats stay readable.
- The lock is Megolm (vodozemac), as in Matrix. A member's phone makes a sending session for each group, and hands its key to every other member's phone inside the Olm session it has with that phone. A message, an edit or a reaction is locked once for the whole group: `olm_type` 2, `ciphertext` = `<session id>:<Megolm message>`. The message id and the chat are bound inside; files work as in a one-to-one chat.
- Each session is announced to the server with a signature by the maker's phone over `sis-group-v1|<user>|<chat>|<session>`. A receiving phone keeps a key only when that signature, the maker, the chat and the session all agree, so one member cannot write as another.
- A new session is made when a member left or was removed, when a member has a new phone, after 100 messages and after 7 days. The server enforces the first two: a message locked with an older session, or with one that some member's phone was not handed, is refused (GKEY1, GKEY2) and the phone locks it again. So a removed member cannot open what is said afterwards, even with every row of the database.
- Who joins with the history asks for the older keys, and gets each from the first message they may read. Only the phone that made the session hands it out: a key passed on by anybody else would come with nothing but that person's word for whose it is. So a newcomer reads older messages once their writers' phones are online, and not those of somebody who left or has a new phone since. Who joins without the history gets none.
- A member is handed a key once. A new phone of an old member does not get the old keys, because the server could invent such a phone; the member's own backup is what brings old messages back.
- A key on its way is stored by the server only as Olm ciphertext, and is dropped once the phone has kept it.
- A phone takes a session only from its maker, over the Olm session it has with them. A key from a member whose code was compared and whose keys changed waits until the change was looked at.
- What a phone once knew as a locked group or a locked private chat stays that: when the server's chat list calls it anything else, nothing is sent. A locked group opens no message locked any other way.
- The chat's id is inside every locked message, so one cannot be shown in another chat. Released versions neither write nor check it: a message from one of them does not have this protection.
- A member whose security code was compared and whose keys changed stops the sending to the group until the change was looked at, as in a one-to-one chat.
- Known limits: the names in a group notification are the ones the server sends with it; the sender is checked, the name is not. The server says who the members are, so it could add an account of its own; that member is visible in the member list on every phone. It also says from which message on a newcomer may read, within the sessions of the phone that answers. A key change of somebody whose code was not compared shows in the private chat with them, not in the group. The server sees who is in a group, who writes when, and the sizes.

### Group cleanup and the storage sweeper (rule 19)

- `pg_cron` job `group-cleanup` runs daily at 03:17, calling `app_private.cleanup_empty_groups(batch)` (security definer, empty search_path, no grants to public/anon/authenticated).
- It targets titled, non-system groups (1:1, bot and system chats are never touched) with no current non-bot member whose last departure is at least 90 days ago, and that still hold messages or a group photo. The Debug group follows the same rule (owner Q-33). At most `batch` (50) groups per run, taken with `FOR UPDATE SKIP LOCKED`.
- Per group: it queues each attachment, its `.t` thumbnail, the link-card picture and the group photo (`avatar_path` set to null) in `app_private.storage_removal_queue`; deletes polls (options and votes cascade), reactions and all messages; and writes one row to `app_private.group_cleanup_log` (conversation id, counts, time; no content; no foreign key, so the row outlives the group; RLS on, no grants to public/anon/authenticated). The conversation row is kept so former members keep the chat. A second run finds nothing to do.
- Storage cannot be deleted from SQL, so the edge function `storage-sweeper` (deployed with `--no-verify-jwt`) does it. `pg_cron` job `storage-sweeper` runs every 10 minutes and calls `app_private.run_storage_sweeper()`, which posts with pg_net to the Vault secret `sweeper_url`, header `x-sweeper-secret` from the Vault secret `sweeper_secret`. Where either secret is missing (local, CI) or the queue is empty, it does nothing.
- Auth of the function: the header is compared in constant time with its env secret `STORAGE_SWEEPER_SECRET`; missing or wrong secret gives 401, a non-POST gives 405. The release workflow sets one new random secret on both sides every release (same pattern as the sales function), never printed. Users cannot call it.
- The function reaches the queue only through `public.sweeper_claim(batch)` and `public.sweeper_done(ids)`, executable by `service_role` only. `sweeper_claim` takes up to 200 rows (fewest attempts first, attempts +1) and drops from the queue, without removing, any path a live message still uses (attachment or its `.t`; link-card picture of a message that still has a card) or that is a current group or profile picture. A failed removal stays queued and sinks behind fresh rows. Paths and the secret are never logged.
- This sweeper also empties the queue that `delete_message` and `drop_group_if_unused` fill.
- `pg_cron` job `attachment-orphan-cleanup` runs daily at 03:41 and calls `app_private.queue_orphan_attachments(batch)` (security definer, empty search_path, no grants to public/anon/authenticated; batch 500, at most 1000). It only enqueues: every `attachments` object older than 30 days that no message points to (neither its name nor its name with `.t`/`.s` removed matches `messages.attachment_path`) goes into `app_private.storage_removal_queue` (no duplicates); the storage-sweeper removes the files through the Storage API and re-checks each path in `sweeper_claim`. It returns a count only and logs no path. The 30 days give a queued send time to retry. Accepted residual (Low): a send older than 30 days that retries between the sweeper's check and the removal can lose its file.

### Sales total command (accepted risk)

- The `sales-total` edge function signs in to the owner's sales source system and reads one total from its summary page. It offers only plain HTTP (no TLS). This is an **accepted risk**, recorded by the owner on 2026-10-24 and 2026-11-01 (owner decisions log, local).
- What the owner accepts:
  - **Plain-HTTP exposure:** the source user name, password and the total travel readable over the internet on every sign-in.
  - **Fake total:** anyone on the path can change the reply, so the shown total may be false. The reply says it comes from the source and shows the fetch time.
  - **The sales source's terms:** the owner is a partner of the sales source using his own business account; automated reading is his decision.
  - **Account lockout:** repeated failed sign-ins may lock the account. Three failures in a row turn the reader off until the owner turns it on again.
  - **Responsibility:** the owner is responsible for the sales source account. He states it can only read, not change data.
- Limits that keep the risk small (checked by the security gate):
  - The credentials live only in edge-function secrets (`SALES_SOURCE_URL`, `SALES_SOURCE_USER`, `SALES_SOURCE_PASSWORD`). They never reach the app, a URL query, a log line, an error, a chat message or a database row.
  - The function is started only by the database with a shared secret header. It requests one fixed path and never forwards the command text.
  - The reply is read up to 1 MiB, and the total is matched only in a short window after its label. Any other shape gives "no result"; the raw page is never stored or shown.
  - Only the date, time, total and fetch time are stored, with one audit row per command. No push carries the total.
- The owner should change the sales source password regularly, and at once after any sign of misuse or a kill-switch event. The real fix is HTTPS with a read-only key on the source's side.

## Runbook

- **Allow a member:** insert the row directly against the project, through the
  Supabase SQL editor or `psql`:
  `insert into app_private.allowlist(email) values (lower(btrim('...'))) on conflict do nothing;`
  **Not through a migration.** Migrations are tracked, and a tracked file must
  never contain a personal email address (see the repository hygiene rule). The
  allowlist is membership data, not schema.
- **Revoke a member:** delete the row the same way. Their next request fails
  `has_app_access()`; the app shows *Access denied*. Existing tokens do not
  need revoking — the gate is checked per request, not at sign-in.
- **Lost or stolen phone:** the member signs in on another device; `activate_session()` makes it the only active device. No admin action needed.
- Allowlist emails are stored lower-case and trimmed (a check constraint enforces it) and compared against the confirmed `auth.users` email, normalised the same way. JWT claims are never used for authorisation.
- **Every new `public` table** must `enable row level security` and `revoke all ... from anon, authenticated`, then grant only what policies allow — Supabase's default privileges grant both roles full access to new tables, and RLS does not cover `TRUNCATE`.
- Profiles are readable by an active member **only for accounts that are
  themselves allowlisted**. Anyone who completes Google sign-in gets a
  `profiles` row — Google Play's automated pre-launch testing created eleven
  such accounts on 2026-09-21 — so a contact list scoped only by
  `has_app_access()` would list strangers by name and let any member enumerate
  everyone who ever signed in. Do not widen it back. The sign-up hook (see Sign-in flow) now also stops a
  stranger's Google sign-in from creating the row at all.
- **Never** grant `anon` or `authenticated` anything on `app_private`; never disable RLS on a `public` table.

### Staff chats and their command words

- The names of the two staff chats and their command words are not in the code or the app. They live only in a private function pack that is installed outside git by `tool/private_install.sh` from the owner's computer only (gzip, content-hash version, checked by `tool/private_check.sql`); no GitHub workflow, secret or runner holds it. The older staff tables, their loader and the two old handler functions were dropped by a migration.
- The app reads the words only through `public.staff_registry()`, a thin wrapper over the pack's panel function: the caller needs an active session and an allowlisted account, must not be the bot account, and must still be a member of the staff chat. Anyone else, and any pack error, gives zero rows.
- Each staff chat has one gate (`admin_on_message`, `sales_on_message`) that checks the sender (the owner, or for the second chat the owner or a command admin) and calls the one generic hook `app_private.private_dispatch` exactly once. A missing hook is silent; a hook error gives one generic error reply. The hook maps each word to its chat and role from a fixed table and re-checks the role; an unknown word changes nothing.
- A confirmation card is answered only by `public.admin_answer`, which keeps the card's life (key and kind must match, owner and membership are checked) and hands private cards to the pack; any other card is stale.
- The install on the owner's computer checks the pack on the live database (the release only runs the public-side hash check against production): pack version equals the proven version, the public functions it relies on are unchanged (hash list in `tool/private_check.sql`), and every `private_*` function is owned like the gate, definer, empty search_path and not executable by any API role.
- Deployment details and the real names are kept in the private notes.

- Any future login role (database user that can log in) inherits PUBLIC execute on `net.*` (outbound HTTP) and `cron.schedule/unschedule`; a read-only role for tools must have those revoked first, which is why the bot's phone-detail read is a function and not a role.
