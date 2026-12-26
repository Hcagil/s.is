# Proofs and checks of locked chats

This folder holds the machine checks of the app's end-to-end locking:

- the protocol, proved with ProVerif;
- the app's own Rust crypto files, checked on every case of a bounded set;
- the app's own Dart decision code, explored on every sequence of steps up
  to a bound against a server played by the test.

Nothing here is claimed beyond what the two scripts below print.

## Running it

You need:

- **ProVerif 2.05.** With nix: `nix build nixpkgs#proverif`, or
  `nix build -f <nixpkgs checkout> proverif`. check.sh does this by itself
  when `proverif` is not on PATH (set `NIXPKGS` to use a local nixpkgs).
- **Rust**, with cargo. The crate in proof/rust uses the same pinned crates as
  rust/.
- **Flutter and Dart**, as for the app. Run `flutter pub get` once.
- `python3`.

Then:

    bash proof/check.sh        # everything; non-zero exit on any difference
    python3 proof/mutate.py    # plants changes one by one, prints a table
    PROOF_DEPTH=3 flutter test --no-pub proof/dart/explore_test.dart   # a deeper bound

check.sh also builds rust/ (the library the Dart tests load), runs
`dart analyze proof/dart` and `tool/check_pattern.sh`. On a 4-core machine,
with the Rust crates already built, the last run took 312 s. The two larger
olm.pv runs took about 65 s and 125 s, the run without the directory about
55 s, and the exploration about 50 s. The first Rust build adds a few minutes. mutate.py works in a
temporary copy and never changes the checkout.

## What the attacker is, and what is assumed

The attacker is the server and the network. They may read, drop, delay,
replay, reorder and rewrite anything, and they hold accounts of their own.
They cannot make another account's keys.

docs/SECURITY.md says what the app trusts the server for. Each such trust
is a switch in the models: the property is proved with it on, and check.sh
also runs the model with it off and expects the property to fail there.

| Assumption | Where | Run without it |
|---|---|---|
| The key directory gives a person's own keys, or the two people compared security codes | `DIR`, olm.pv | private text is not secret |
| The roster the server gives for a group is true; keys go only to phones in it | `ROSTER`, megolm.pv | earlier group messages are not secret |
| The first message a member who asks may read is the one the server names | `HIST`, megolm.pv | earlier group messages are not secret |
| Messages from apps released before the chat id was written into the envelope are bound to their message id only (accepted in docs/SECURITY.md) | `OLDAPPS`, olm.pv | text authenticity holds for the id, not for the chat |
| A first message in a chat the phone knows nothing about is opened in a notification with the identity key given in the push; the app checks it when it opens the message | peek.pv holds only messages opened with the sender's own key to authenticity | — |
| megolm.pv and peek.pv take the directory as honest (no switch); olm.pv shows what the directory assumption buys | megolm.pv, peek.pv | — |
| The security code is compared only once a session exists (the app offers it only then) | layer 3 also explores a comparison before any session | — |
| vodozemac's Olm and Megolm are correct | abstracted in the models; bounded checks in layer 2 | — |

## Layer 1: what is proved (proof/protocol)

These hold for any number of sessions, messages and runs, in the models.
`gen.py` writes each variant: `python3 gen.py MODEL.pv SWITCH...`.

### olm.pv: one-to-one chats

Olm is modelled at the level of its 3DH key agreement, with one
authenticated-encryption key per sending direction. The double ratchet's
forward secrecy and its healing after a compromise are not claimed.

With `DIR`:

- What B shows under A's name in chat ch for message id i, A locked for B
  in ch with id i.
- A file opens only as the part (main or small) it was locked as; its key
  travels inside the envelope.
- A reaction opens only on its message, under its reactor.
- Text, file and emoji between honest phones stay secret.
- Honest runs reach the end (three sanity queries).

### megolm.pv: groups

A session is a one-way ratchet r0 → r1 → r2 with a signing key. The
signing key's public half is the session id. A key exported at index j
opens messages j and later, and cannot sign. Three indices stand for the
chain.

The model covers:

- the maker's signed announcement;
- keys handed out over Olm only by the maker's own phone;
- a member asking for a key;
- a member handed the session, one removed before a new session, and one
  who joins later without history;
- a key of one session stolen at index 1.

With `ROSTER` and `HIST`:

- A message shows under a member's name, in a chat and under an id, only if
  that member locked it for that chat and id.
- A session's messages stay secret from anyone never handed the session.
  That includes a member removed before the session was renewed. In the
  model, removal is "not handed the new session"; whether the app renews
  when it should is explored in layer 3, up to its bound.
- A member who joins without history does not read earlier messages.
- A key stolen at index 1 opens messages 1 and later of its own session, and
  nothing earlier or of another session.
- Honest runs reach the end.

### peek.pv: notifications

The phone opens a pushed Olm message with copies of what its store holds,
and shows it in the pushed chat's notification. With both of the app's
rules on, `CHAT` (the chat named inside must be the pushed one) and
`GROUPOLM` (a chat known as a group takes no Olm message):

- In a chat the phone knows as a group, a notification shows under a member's
  name only what that member locked for it.
- A message opened with its sender's own key shows only in the chat, and
  under the id, it was locked for.

Each rule on its own is shown to be needed for its property.

## Layer 2: checked up to a bound (proof/rust)

The crate compiles the app's files unchanged, through `#[path]`:

- rust/src/api/chat_file_crypto.rs
- rust/src/api/megolm.rs
- rust/src/api/olm.rs
- rust/src/c_api.rs (the iPhone notification peeks)
- rust/src/notice.rs

Every case in the sets below is run. These are tests over a finite set,
not proofs: the proof tools available here do not take Rust, so the real
functions are run on every case of each bounded set instead.

**Files**, over these sets:

- lengths 0, 1, 2, 15, 16, 17 and every length within 2 bytes of 1, 2 and 3
  chunks of 64 KiB, for all three parts;
- every chunk's layout, held against an independent decryption: 19-byte head,
  4-byte big-endian counter, last-chunk flag;
- every split of the reads, with interruptions;
- every cut and every one-bit change of a two-chunk file;
- every bit of files up to 400 bytes;
- every sequence of up to four chunks drawn from two files under one key;
- appended bytes;
- every part against every other part;
- a wrong key;
- nothing is left on disk when a file does not open.

**Megolm.**

- In a session of 6 messages, a key exported at index e opens exactly the
  messages from e on, for every e, and never exports an earlier index.
- Merges keep the earlier index and never mix sessions.
- Every one-bit change of a message at indices 0 to 2 is refused, or opens
  as the same text at the same index. The run prints which changes open.
- Cuts, another session and bad pickles are refused.

**Olm.**

- A signature checks only for its key and text.
- Messages open once, and only on the receiving side.
- A pre-key message opens only with its sender's identity key and uses up the
  one-time key.
- Pickles need their key.

**Notification peeks.**

- A group message opens only as its maker's, in its chat and under its id.
  This is checked over every combination of 2 chats, 2 senders, 2 ids and 2
  sessions.
- A group key in a push is taken only for the session, chat and sender it
  names.
- Private and first messages open only under their id and, when a chat is
  given, only under the chat they name.

## Layer 3: explored up to a bound (proof/dart)

`explore_test.dart` wires the app's own code as main.dart does, over the
real encrypted store and the compiled vodozemac library
(test/support/real_phone.dart). That code is:

- TextLocker, GroupLocker and the message opener;
- LockedVotes;
- the security code store;
- the notification peek.

Only the server is played. check.sh also runs fixed three-step slices for
the rules that need a step before and after (compare, then a new phone, then
a send or a message; send, then a member leaves or the server relists the
chat, then send). The exploration runs every sequence of up to
`PROOF_DEPTH` steps, 2 by default in check.sh, over 27 steps. Each sequence
starts from a fresh phone. The run prints the number of sequences and how
often each kind of event happened, so a run that checks nothing would show.

The steps are:

- ben sends in a private chat or a group, also twice at once and during a
  key exchange;
- ana writes privately (also with the push before the message) or to the
  group;
- eve writes to the group, or hands out a key in ana's name;
- the server moves the last row to the other chat, gives it another id or
  sender, or pushes its notification under its own or the other chat;
- the server lists the private chat as a group, as the system chat, or the
  group as private; it says the group is not locked, or lists no keys for ana;
- eve joins, ana leaves, or ana gets a new phone;
- ben compares codes with ana (also before any session);
- eve asks for ben's group key;
- ana and eve vote, over Olm or with their own group sessions.

These invariants are checked after every step:

- Once a chat is locked, also by this phone's own send, nothing readable is
  sent in it.
- A chat known as private is never locked as a group, and a known group
  never for one phone.
- A text from a new phone of a member whose code was compared shows only
  once the change is recorded and the member is asked.
- A key goes only to someone in the roster, on the phone listed, and only to
  the phone whose code was compared.
- After a member leaves, nothing is locked with a session that member holds.
- A group starts no more sessions than it needs, also when sends race.
- What the phone shows, and what a notification shows, is what its sender
  wrote for that chat and id.
- In a locked group, a ballot counts only if it came in a group session and
  from someone in the roster.
- Nothing is lost: at the end the server turns honest and delivers
  everything again, and every message an honest member wrote opens in its
  own row.

These test files keep single traces of the same kind as permanent tests:

- test/features/chat/locked_played_server_test.dart
- test/features/chat/locked_misplaced_copy_test.dart
- test/features/crypto/data/peek_played_server_test.dart

## Planted changes (proof/mutate.py)

mutate.py changes one rule at a time in a temporary copy and reruns the
check that covers it. It first runs every check unchanged, and those runs
must pass. A change counts as caught only if it applied, compiled, and the
check then failed. The planted changes are:

- **Models (4):**
  - a key taken from a phone other than its maker;
  - the group envelope's id not compared;
  - the private envelope's chat not compared;
  - the small file part opened under the main label.
- **Rust (5):**
  - the small part locked under the main label;
  - the last chunk not marked as last;
  - a group key exported one message late;
  - the notification not comparing the message id;
  - the notification not comparing the chat.
- **Dart (18):**
  - a copy for another row using up the message;
  - a failure remembered without its sender;
  - a key kept from a phone other than its maker (both places);
  - a key handed to someone outside the roster;
  - a locked group opening a private message;
  - an opened text cached without its chat;
  - a locked chat changing kind;
  - an Olm ballot counted in a locked group;
  - a group ballot counted from outside the roster;
  - the notification not comparing the chat;
  - the notification taking a private message in a group;
  - compared keys not held against a new phone;
  - two group sends not taken one at a time;
  - a private send not remembering the chat as locked;
  - a group send not remembering the group as locked;
  - a new phone of a compared member not noticed without a session;
  - a session kept for a member who left;
  - a session renewed for every message.

The last run caught 26 of 27 in 395 s, and every unchanged check passed.
One was not caught: taking group sends one at a time (`_serial` in
GroupLocker.seal). Without it, the two sends raced in the exploration still
start one session, so the bounded race does not reach the interleaving that
the wrapper rules out.

The app checks that a group key comes from its maker in two places. Each one
alone is covered by the other, so that planted change removes both.

## What is not covered

- The server's SQL rules (who may read a row, who is in a roster, which
  history start a member gets) are trusted as stated above, not verified.
- The match between each model and the code is written by hand. The planted
  changes show that the checks notice when a modelled rule is removed from
  the code, not that every rule of the code is modelled.
- Olm's forward secrecy and post-compromise healing; Megolm beyond three
  indices in the model; vodozemac's own code.
- File sizes up to the 2 GiB limit (the bound is 3 chunks).
- The Kotlin and Swift code around the notification peeks; Swift is reached
  only through the C functions above.
- Readable rows arriving in a locked chat (how such a message is doubted),
  LockedSender and the send queue are covered by the app's own tests, not
  here.
- A group session made by someone outside the roster opens under that
  person's own name (a member who left keeps the messages they sent).
- More than one phone per person; key backup and sign-out; step sequences
  longer than the bound.
