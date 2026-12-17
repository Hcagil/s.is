# Admin view files: bytes spec (version 1)

Files travel both ways between the owner's phone and the computer bridge. The
file body is encrypted by the sender and parked in a private bucket; the key,
name and type travel only inside a sealed admin-view item (the existing
X25519 + HKDF + ChaCha20-Poly1305 relay, see `rust/src/api/admin_view_crypto.rs`
and the bridge's `admin_view_crypto.py`). The server sees only random bytes at
a random path. Pattern: Signal's `AttachmentPointer` (key, size, digest carried
inside the encrypted message; ciphertext uploaded separately,
signalapp/Signal-Android `SignalService.proto`).

Limits (owner decisions): any file type, at most 25 MiB (26,214,400 bytes) of
plaintext per file; a file waits on the server at most 7 days and is deleted as
soon as the receiver has it.

## 1. Pointer (inside the sealed item)

JSON object, UTF-8, put in a sealed item (up: at most 8241 wire bytes; down:
65585; a pointer is about 600 bytes, far below both):

| field | type | rule |
|---|---|---|
| `kind` | string | `"file"` |
| `v` | int | `1`. A receiver that sees another `v` shows "update needed" and does not download. |
| `dir` | string | `"up"` (phone to computer) or `"down"` (computer to phone). Must equal the direction of the sealed item that carries it. |
| `path` | string | object path in bucket `admin-files`: `<uploader uid>/<32 lowercase hex>`; the 32 hex are 16 random bytes. No name, type or conversation in it. |
| `key` | string | base64 (standard, padded) of the 32-byte per-file key. Fresh random per file, never reused, never sent outside the sealed item. |
| `size` | int | plaintext bytes, 0..26214400. |
| `csize` | int | ciphertext bytes; must equal `size + 16 * max(1, ceil(size / 65536))`. |
| `digest` | string | lowercase hex SHA-256 of the whole ciphertext object. |
| `name` | string | plaintext file name, 1..255 UTF-8 bytes. Display only, never a path (see 5). |
| `mime` | string | plaintext media type, e.g. `application/pdf`; `application/octet-stream` when unknown. Display only. |
| `exp` | int | unix seconds = upload time + 7 days. A receiver does not fetch after `exp`, and refuses an `exp` later than now + 7 days + 5 minutes (clock skew). |
| `conv` | string, optional | the Talk conversation id the file belongs to. Plain, but only inside the sealed item. |
| `text` | string, optional | caption. |

Unknown extra fields are ignored. Missing or wrong-typed required field: drop
the item (acknowledge it so it does not block the queue), never download.

## 2. Ciphertext object

AEAD: ChaCha20-Poly1305 (RFC 8439, 12-byte nonce, 16-byte tag), the primitive
both sides already have: Rust crate `chacha20poly1305` (in `rust/Cargo.toml`),
Python `cryptography.hazmat.primitives.ciphers.aead.ChaCha20Poly1305`
(`encrypt(nonce, data, aad)` / `decrypt(nonce, data, aad)`, key 32 bytes,
nonce 12 bytes; cryptography.io "AEAD" docs). Chunked ("STREAM", Hoang,
Reyhanitabar, Rogaway, Vizar 2015, as in Tink streaming AEAD) so a 25 MiB file
is never held in memory:

- Plaintext is cut into chunks of exactly 65536 bytes; the last chunk is 1..65536
  bytes. An empty file is one empty final chunk (16 tag bytes).
- Chunk `i` (counter from 0) is sealed with the per-file `key`,
  - nonce (12 bytes) = `0x00 0x00 0x00` || `last` (1 byte, `0x01` for the final chunk,
    else `0x00`) || `i` as unsigned 64-bit big-endian,
  - AAD = ASCII `"sis-af1"` || direction byte (`0x01` up, `0x02` down).
  A fresh key per file makes the deterministic nonce safe (key and nonce pair never repeat).
- Object = concatenation of the sealed chunks, no header. Every chunk is 65552
  bytes except the last.

Receiver, in this order, never skipping a step:
1. Check `exp` (not past, not beyond now + 7 days + 5 minutes), `size`, `csize` limits and the `csize` formula above.
2. Download to a temporary file in a private folder (mode 600), stop if more than
   `csize` bytes arrive, require exactly `csize`.
3. SHA-256 the object (while downloading) and compare with `digest`
   (constant-time). Mismatch: delete the temp file, do not decrypt.
4. Decrypt chunk by chunk into a second temp file; the chunk that has the
   final flag must be the last one and the object must end there (no
   truncation, no reordering, no appended data). Any tag failure: delete both
   temp files.
5. Only now move the plaintext to its final place, then delete the object
   from the bucket (section 4).

## 3. Server side (migration `20261221120000_admin_files_bucket.sql`)

Private bucket `admin-files`, `file_size_limit` 26220800 (= 25 MiB + 400 chunk
tags), `allowed_mime_types` `application/octet-stream` (the blob is ciphertext;
the real type is in the pointer). Only the owner and the admin-view bridge can
insert, read or delete; nobody else, not anon. Upload path must be
`<own uid>/<32 hex>`. Upload cap per uploader: 10 per 10 minutes and 20 live
objects. Objects older than 7 days are queued hourly and removed by the
storage sweeper.

## 4. Flows

Upload (sender, with its own session): encrypt, `POST` to Storage at
`admin-files/<own uid>/<32 hex>` with `Content-Type: application/octet-stream`
(Storage endpoint `/storage/v1/object/admin-files/<path>`), then send the
pointer as a sealed item. Upload first, pointer second: a pointer never refers
to a missing object. If the pointer send fails, the sender deletes the object.

Every attempt, including a retry after a failure, uses a new per-file key and a
new random path; a key or path is never reused.

Download (receiver, with its own session): only `GET
/storage/v1/object/authenticated/admin-files/<path>` with the session token. No
signed URLs (they carry no session and would sit in logs). Before any fetch or
delete the receiver checks `path` matches `^<uuid>/[0-9a-f]{32}$` and the uuid
equals the expected sender (the other side's uid for this admin-view link). Then section 2. After
success: `DELETE` the object (Storage API, policy allows owner and bridge to
delete in this bucket). Deleting is best effort; if it fails the 7-day sweep
removes it.

Receiver offline: the sealed item queue already waits up to 7 days, and so does
the object; a file that is past `exp` is shown as "expired" and nothing is fetched.

## 5. Receiver safety

- `name` and `mime` are untrusted text. The stored file name is the stored
  name of the receiving app (for example a random id plus a sanitised
  extension), never `name` joined to a folder. Strip path separators, control
  characters and direction marks for display; cap at 255 bytes.
- The computer bridge writes files into one private folder (mode 600, folder 700)
  with create-new and no-follow-symlink writes (`O_CREAT|O_EXCL|O_NOFOLLOW`), never
  executes them, keeps a size and count cap, and does not open them.
- Never put `key`, `name`, `mime` or `conv` in a plain column, log line, path or
  error message.
- The phone wipes downloaded files and any pending pointers on admin-view sign-out
  or unlink. On unlink the computer does the same: it wipes the private folder,
  its pending file pointers and its own pending uploads (best-effort delete of
  those objects in the bucket).
