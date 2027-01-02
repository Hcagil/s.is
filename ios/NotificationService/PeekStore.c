#include "PeekStore.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "sqlite3.h"

static void wipe_free(char *s) {
  if (s == NULL) return;
  size_t len = strlen(s);
  volatile unsigned char *p = (volatile unsigned char *)s;
  for (size_t i = 0; i < len; i++) p[i] = 0;
  free(s);
}

void sis_peek_free(SisPeekRows *rows) {
  if (rows == NULL) return;
  for (int i = 0; i < rows->session_count; i++) {
    if (rows->session_ids) wipe_free(rows->session_ids[i]);
    if (rows->session_peer_ids) wipe_free(rows->session_peer_ids[i]);
    if (rows->session_identity_keys) wipe_free(rows->session_identity_keys[i]);
    if (rows->session_pickles) wipe_free(rows->session_pickles[i]);
  }
  free(rows->session_ids);
  free(rows->session_peer_ids);
  free(rows->session_identity_keys);
  free(rows->session_pickles);
  wipe_free(rows->owner_id);
  wipe_free(rows->peer_user_id);
  wipe_free(rows->peer_name);
  wipe_free(rows->stored_body);
  wipe_free(rows->stored_sender);
  wipe_free(rows->stored_special);
  wipe_free(rows->account);
  wipe_free(rows->key_elsewhere);
  wipe_free(rows->stored_content);
  wipe_free(rows->group_held);
  wipe_free(rows->group_chat);
  memset(rows, 0, sizeof *rows);
}

/* One text column of the first row of sql, bound to a (and b); *out stays NULL when there is no row. */
static int query_text(sqlite3 *db, const char *sql, const char *a, const char *b, char **out) {
  sqlite3_stmt *stmt;
  *out = NULL;
  int rc = sqlite3_prepare_v2(db, sql, -1, &stmt, NULL);
  if (rc != SQLITE_OK) return rc;
  rc = sqlite3_bind_text(stmt, 1, a, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK && b != NULL) rc = sqlite3_bind_text(stmt, 2, b, -1, SQLITE_TRANSIENT);
  if (rc != SQLITE_OK) {
    sqlite3_finalize(stmt);
    return rc;
  }
  rc = sqlite3_step(stmt);
  if (rc == SQLITE_ROW) {
    const unsigned char *text = sqlite3_column_text(stmt, 0);
    if (text != NULL) {
      *out = strdup((const char *)text);
      if (*out == NULL) rc = SQLITE_NOMEM;
    }
  }
  sqlite3_finalize(stmt);
  return (rc == SQLITE_ROW || rc == SQLITE_DONE) ? SQLITE_OK : rc;
}

static char *dup_col(sqlite3_stmt *s, int i) {
  const unsigned char *text = sqlite3_column_text(s, i);
  return text == NULL ? NULL : strdup((const char *)text);
}

static int read_sessions(sqlite3 *db, const char *peer, SisPeekRows *out) {
  sqlite3_stmt *stmt;
  int rc = sqlite3_prepare_v2(db, "SELECT session_id, peer_user_id, peer_identity_key, pickle FROM olm_sessions WHERE peer_user_id = ?1 ORDER BY last_used_at DESC LIMIT 16", -1, &stmt, NULL);
  if (rc != SQLITE_OK) return rc;
  rc = sqlite3_bind_text(stmt, 1, peer, -1, SQLITE_TRANSIENT);
  if (rc != SQLITE_OK) {
    sqlite3_finalize(stmt);
    return rc;
  }
  out->session_ids = calloc(16, sizeof(char *));
  out->session_peer_ids = calloc(16, sizeof(char *));
  out->session_identity_keys = calloc(16, sizeof(char *));
  out->session_pickles = calloc(16, sizeof(char *));
  if (!out->session_ids || !out->session_peer_ids || !out->session_identity_keys || !out->session_pickles) {
    sqlite3_finalize(stmt);
    return SQLITE_NOMEM;  /* the caller's sis_peek_free frees what was made */
  }
  while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
    char *id = dup_col(stmt, 0), *pid = dup_col(stmt, 1), *key = dup_col(stmt, 2), *pickle = dup_col(stmt, 3);
    if (!id || !pid || !key || !pickle) {
      wipe_free(id);
      wipe_free(pid);
      wipe_free(key);
      wipe_free(pickle);
      sqlite3_finalize(stmt);
      return SQLITE_NOMEM;
    }
    int n = out->session_count;
    out->session_ids[n] = id;
    out->session_peer_ids[n] = pid;
    out->session_identity_keys[n] = key;
    out->session_pickles[n] = pickle;
    out->session_count = n + 1;
  }
  sqlite3_finalize(stmt);
  return rc == SQLITE_DONE ? SQLITE_OK : rc;
}

/* Opens read-only (or read-write when writable, never creating a file) and unlocks with the raw key; the read-only pragmas forbid writes. */
static int open_keyed(const char *path, const char *key_hex, sqlite3 **db, int writable) {
  char pragma[96];
  *db = NULL;
  int rc = sqlite3_open_v2(path, db, writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, NULL);
  if (rc == SQLITE_OK) {
    snprintf(pragma, sizeof pragma, "PRAGMA key = \"x'%s'\";", key_hex);
    rc = sqlite3_exec(*db, pragma, 0, 0, 0);
    { volatile char *w = pragma; for (size_t i = 0; i < sizeof pragma; i++) w[i] = 0; }
  }
  if (rc == SQLITE_OK) {
    rc = sqlite3_exec(*db, writable ? "PRAGMA busy_timeout = 100; PRAGMA cache_size = -256; PRAGMA mmap_size = 0;" : "PRAGMA busy_timeout = 1000; PRAGMA query_only = 1; PRAGMA cache_size = -256; PRAGMA mmap_size = 0;", 0, 0, 0);
  }
  if (rc != SQLITE_OK && *db != NULL) {
    sqlite3_close(*db);
    *db = NULL;
  }
  return rc;
}

/* A plain SQLite (no cipher build) answers PRAGMA cipher with no row: refuse it, it would ignore the key. */
static int cipher_present(sqlite3 *db) {
  sqlite3_stmt *stmt;
  int ok = 0;
  if (sqlite3_prepare_v2(db, "PRAGMA cipher;", -1, &stmt, 0) != SQLITE_OK) return 0;
  if (sqlite3_step(stmt) == SQLITE_ROW) {
    const unsigned char *name = sqlite3_column_text(stmt, 0);
    ok = name != NULL && name[0] != '\0';
  }
  sqlite3_finalize(stmt);
  return ok;
}

static int read_all(sqlite3 *db, const char *conversation_id, const char *message_id, const char *sender_key, const char *sender_id, const char *group_session, SisPeekRows *out) {
  int rc = sqlite3_exec(db, "BEGIN;", 0, 0, 0);
  if (rc != SQLITE_OK) return rc;
  rc = query_text(db, "SELECT value FROM meta WHERE key = ?1", "owner_id", NULL, &out->owner_id);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT value FROM meta WHERE key = ?1", "olm_account", NULL, &out->account);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT json_extract(json, '$.other.id') FROM conversations WHERE id = ?1", conversation_id, NULL, &out->peer_user_id);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT json_extract(json, '$.other.name') FROM conversations WHERE id = ?1", conversation_id, NULL, &out->peer_name);
  char *chat = NULL;
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT '1' FROM conversations WHERE id = ?1", conversation_id, NULL, &chat);
  out->has_chat_row = chat != NULL;
  free(chat);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT body FROM messages WHERE id = ?1 AND conversation_id = ?2 AND deleted IS NULL", message_id, conversation_id, &out->stored_body);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT sender_id FROM messages WHERE id = ?1 AND conversation_id = ?2 AND deleted IS NULL", message_id, conversation_id, &out->stored_sender);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT '1' FROM messages WHERE id = ?1 AND conversation_id = ?2 AND deleted IS NULL AND (poll <> 0 OR contact <> 0 OR json_extract(extra, '$.lat') IS NOT NULL)", message_id, conversation_id, &out->stored_special);
  /* A photo, file, place, contact, sticker, album card or poll, in the shape of its envelope (encodeContent in message_envelope.dart); the names in extra are those of message_row_mapper.dart. No row for a text. */
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT json_object('v', 2, 'i', id, 't', body,"
      " 'k', CASE WHEN instr(json_extract(extra, '$.ap'), '#k=') > 0 THEN substr(json_extract(extra, '$.ap'), instr(json_extract(extra, '$.ap'), '#k=') + 3) END,"
      " 'f', json_extract(extra, '$.f'), 'st', json_extract(extra, '$.st'),"
      " 'al', CASE WHEN json_extract(extra, '$.ac') THEN 1 END, 'loc', CASE WHEN json_extract(extra, '$.lat') IS NOT NULL THEN 1 END,"
      " 'c', CASE WHEN contact <> 0 THEN 1 END, 'p', CASE WHEN poll <> 0 THEN 1 END)"
      " FROM messages WHERE id = ?1 AND conversation_id = ?2 AND deleted IS NULL AND (poll <> 0 OR contact <> 0 OR json_extract(extra, '$.ap') IS NOT NULL OR json_extract(extra, '$.st') IS NOT NULL OR json_extract(extra, '$.ac') OR json_extract(extra, '$.lat') IS NOT NULL)", message_id, conversation_id, &out->stored_content);
  if (rc == SQLITE_OK && group_session != NULL) rc = query_text(db, "SELECT value FROM meta WHERE key = 'group_in:' || ?1", group_session, NULL, &out->group_held);
  if (rc == SQLITE_OK) rc = query_text(db, "SELECT '1' WHERE EXISTS (SELECT 1 FROM conversations WHERE id = ?1 AND json_extract(json, '$.other.id') IS NULL) OR EXISTS (SELECT 1 FROM meta WHERE key = 'held:every:' || ?1)", conversation_id, NULL, &out->group_chat);
  const char *peer = out->peer_user_id != NULL ? out->peer_user_id : sender_id;
  if (rc == SQLITE_OK && peer != NULL) rc = read_sessions(db, peer, out);
  if (rc == SQLITE_OK && sender_key != NULL && sender_id != NULL) rc = query_text(db, "SELECT '1' WHERE EXISTS (SELECT 1 FROM olm_sessions WHERE peer_identity_key = ?1 AND peer_user_id <> ?2)", sender_key, sender_id, &out->key_elsewhere);
  sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);  /* read only: nothing to commit */
  return rc;
}

static int valid_key_hex(const char *s) {
  if (strlen(s) != 64) return 0;
  for (int i = 0; i < 64; i++) {
    if (!((s[i] >= '0' && s[i] <= '9') || (s[i] >= 'a' && s[i] <= 'f'))) return 0;
  }
  return 1;
}

/* DateTime.utc(9999) in microseconds, "private, time not known": the phone's clock must never decide which plain texts show locked; the app lowers it to the server's time. */
#define SIS_HELD_TIME_UNKNOWN 253370764800000000LL

/* Whether a save marks the chat: not at all, as a private one-to-one chat, or as a locked group. */
enum { MARK_NONE = 0, MARK_PRIVATE = 1, MARK_GROUP = 2 };

/* The chat mark (meta 'held:<conv>' as heldMetaKey in the app; prefix "held:every:" is groupHeldSlot's); the earliest time stays. Call inside the row's transaction. */
static int write_mark(sqlite3 *db, const char *prefix, const char *conversation_id) {
  sqlite3_stmt *stmt;
  int rc = sqlite3_prepare_v2(db, "INSERT INTO meta(key, value) VALUES(?3 || ?1, CAST(?2 AS TEXT)) ON CONFLICT(key) DO UPDATE SET value = excluded.value WHERE meta.value = '' OR meta.value GLOB '*[^0-9]*' OR CAST(meta.value AS INTEGER) > CAST(excluded.value AS INTEGER);", -1, &stmt, NULL);
  if (rc != SQLITE_OK) return rc;
  rc = sqlite3_bind_text(stmt, 1, conversation_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_int64(stmt, 2, SIS_HELD_TIME_UNKNOWN);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 3, prefix, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_step(stmt);
  sqlite3_finalize(stmt);
  return rc == SQLITE_DONE ? SQLITE_OK : rc;
}

/* One row, plus the chat mark when mark is set (also without a row for an unknown chat; a private row only into a chat whose partner is peer_user_id, a group's only into a chat with no partner), in one BEGIN IMMEDIATE transaction; *result is 0 saved, 3 skipped, 4 other (only meaningful when SQLITE_OK is returned). */
static int save_once(sqlite3 *db, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros, int mark, int *result) {
  sqlite3_stmt *stmt;
  *result = 4;
  int rc = sqlite3_exec(db, "BEGIN IMMEDIATE;", 0, 0, 0);
  if (rc != SQLITE_OK) return rc;
#define SIS_INBOX_WHERE " WHERE NOT EXISTS (SELECT 1 FROM messages WHERE id = ?7) AND EXISTS (SELECT 1 FROM conversations WHERE id = ?8 AND (?9 = 0 OR (?9 = 1 AND json_extract(json, '$.other.id') = ?3) OR (?9 = 2 AND json_extract(json, '$.other.id') IS NULL)));"
  /* The column content is there from schema 8 on: named only when there is one to save. */
  rc = sqlite3_prepare_v2(db, content == NULL
      ? "INSERT OR IGNORE INTO push_inbox(message_id, conversation_id, sender_id, body, sealed, received_at) SELECT ?1, ?2, ?3, ?4, ?5, ?6" SIS_INBOX_WHERE
      : "INSERT OR IGNORE INTO push_inbox(message_id, conversation_id, sender_id, body, sealed, received_at, content) SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?10" SIS_INBOX_WHERE, -1, &stmt, NULL);
  if (rc != SQLITE_OK) {
    sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);
    return rc;
  }
  rc = sqlite3_bind_text(stmt, 1, message_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 2, conversation_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 3, peer_user_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 4, body, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 5, sealed, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_int64(stmt, 6, received_at_micros);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 7, message_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 8, conversation_id, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_bind_int(stmt, 9, mark);
  if (rc == SQLITE_OK && content != NULL) rc = sqlite3_bind_text(stmt, 10, content, -1, SQLITE_TRANSIENT);
  if (rc == SQLITE_OK) rc = sqlite3_step(stmt);
  sqlite3_finalize(stmt);
  if (rc != SQLITE_DONE) {
    sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);
    return rc == SQLITE_OK ? SQLITE_ERROR : rc;
  }
  int saved = sqlite3_changes(db) == 1;
  char *chat = NULL;
  if (mark && !saved) {
    rc = query_text(db, "SELECT '1' FROM conversations WHERE id = ?1", conversation_id, NULL, &chat);
    if (rc != SQLITE_OK) {
      sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);
      return rc;
    }
  }
  int unknown = chat == NULL;
  free(chat);
  if (mark && (saved || unknown)) {
    /* The group mark first, as in the app: whoever sees the other one sees that this is a group. */
    rc = mark == MARK_GROUP ? write_mark(db, "held:every:", conversation_id) : SQLITE_OK;
    if (rc == SQLITE_OK) rc = write_mark(db, "held:", conversation_id);
    if (rc != SQLITE_OK) {
      sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);
      return rc;
    }
  }
  rc = sqlite3_exec(db, "COMMIT;", 0, 0, 0);
  if (rc != SQLITE_OK) {
    sqlite3_exec(db, "ROLLBACK;", 0, 0, 0);
    return rc;
  }
  *result = saved ? 0 : 3;
  return SQLITE_OK;
}

/* Open, cipher check, schema check, then the insert; *result as in sis_peek_save. The connection is closed before this returns. */
static int save_try(const char *path, const char *key_hex, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros, int mark, int *result) {
  sqlite3 *db = NULL;
  *result = 4;
  int rc = open_keyed(path, key_hex, &db, 1);
  if (rc != SQLITE_OK) return rc;
  if (!cipher_present(db)) {
    sqlite3_close(db);
    return SQLITE_OK;  /* result stays 4 */
  }
  sqlite3_stmt *stmt;
  rc = sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, NULL);
  if (rc == SQLITE_OK) {
    rc = sqlite3_step(stmt);
    int version = rc == SQLITE_ROW ? sqlite3_column_int(stmt, 0) : 0;
    sqlite3_finalize(stmt);
    if (rc == SQLITE_ROW && version < (content == NULL ? 5 : 8)) {
      sqlite3_close(db);
      *result = 1;  /* the app has not migrated yet: never create or migrate a table here */
      return SQLITE_OK;
    }
    rc = rc == SQLITE_ROW ? save_once(db, conversation_id, message_id, peer_user_id, body, content, sealed, received_at_micros, mark, result) : rc;
  }
  sqlite3_close(db);
  return rc;
}

static int save_retry(const char *path, const char *key_hex, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros, int mark) {
  struct timespec start, now;
  if (!path || !key_hex || !conversation_id || !message_id || !peer_user_id || !body || !sealed || !valid_key_hex(key_hex)) return 4;
  clock_gettime(CLOCK_MONOTONIC, &start);
  for (;;) {
    int result;
    int rc = save_try(path, key_hex, conversation_id, message_id, peer_user_id, body, content, sealed, received_at_micros, mark, &result);
    if (rc == SQLITE_OK) return result;
    if (rc != SQLITE_BUSY && rc != SQLITE_LOCKED) return 4;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if ((now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000 > 500) return 2;
    struct timespec nap = {0, 25000000};
    nanosleep(&nap, NULL);
  }
}

int sis_peek_save(const char *path, const char *key_hex, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros) {
  return save_retry(path, key_hex, conversation_id, message_id, peer_user_id, body, content, sealed, received_at_micros, MARK_NONE);
}

int sis_peek_save_private(const char *path, const char *key_hex, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros) {
  return save_retry(path, key_hex, conversation_id, message_id, peer_user_id, body, content, sealed, received_at_micros, MARK_PRIVATE);
}

int sis_peek_save_group(const char *path, const char *key_hex, const char *conversation_id, const char *message_id, const char *peer_user_id, const char *body, const char *content, const char *sealed, long long received_at_micros) {
  return save_retry(path, key_hex, conversation_id, message_id, peer_user_id, body, content, sealed, received_at_micros, MARK_GROUP);
}

int sis_peek_read(const char *path,const char *key_hex, const char *conversation_id, const char *message_id, const char *sender_key, const char *sender_id, const char *group_session, SisPeekRows *out) {
  struct timespec start, now;
  memset(out, 0, sizeof *out);
  if (!path || !key_hex || !conversation_id || !message_id || !valid_key_hex(key_hex)) return 1;
  clock_gettime(CLOCK_MONOTONIC, &start);
  for (;;) {
    sqlite3 *db = NULL;
    int rc = open_keyed(path, key_hex, &db, 0);
    if (rc == SQLITE_OK) {
      if (!cipher_present(db)) {
        sqlite3_close(db);
        return 1;
      }
      rc = read_all(db, conversation_id, message_id, sender_key, sender_id, group_session, out);
      sqlite3_close(db);
    }
    if (rc == SQLITE_OK) return 0;
    sis_peek_free(out);
    if (rc == SQLITE_NOTADB || rc == SQLITE_CORRUPT || rc == SQLITE_CANTOPEN) return 1;
    if (rc != SQLITE_BUSY && rc != SQLITE_LOCKED) return 3;
    /* The busy timeout alone does not cover every lock: retry the whole read for about 1 s. */
    clock_gettime(CLOCK_MONOTONIC, &now);
    if ((now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000 > 1000) return 2;
    struct timespec nap = {0, 25000000};
    nanosleep(&nap, NULL);
  }
}
