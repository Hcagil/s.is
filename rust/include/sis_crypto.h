#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

/**
 * Olm round trip through the same wrapper Dart uses: returns 0 when "hi" encrypted by one account decrypts on another, else the number of the failing step (1..5).
 */
int32_t sis_olm_selftest(void);

/**
 * Return codes: 0 ok; 1 bad argument; 2 pickle or key rejected; 3 cannot decrypt; 4 envelope refused (not a message this version knows, its id is not message_id, or it names another chat than conversation_id); 5 output buffer too small; 6 internal error; 7 (sis_peek_session, sis_peek_inbound and sis_peek_group only) ok, and the message is not a text: out holds its whole envelope for sis_notice_text and sis_notice_picture. On 0, out holds out_len bytes of UTF-8 text (not NUL terminated). key is the 32-byte pickle key. Strings are NUL-terminated UTF-8; ct_b64 is the standard base64 of the Olm message body. Nothing is ever saved; every secret buffer made inside is wiped before return.
 */

/** Session id inside a pre-key message (olm_type 0); written to out. */
int32_t sis_peek_prekey_session_id(const char *ct_b64, int32_t olm_type, uint8_t *out, size_t out_cap, size_t *out_len);

/** Decrypts with a copy of a stored session pickle (olm_type 0 or 1). */
int32_t sis_peek_session(const uint8_t *key, size_t key_len, const char *pickle, const char *message_id, const char *conversation_id, const char *ct_b64, int32_t olm_type, uint8_t *out, size_t out_cap, size_t *out_len);

/** Like sis_peek_session, for a reaction: writes the emoji of the reaction envelope (bound to message_id and reactor_id). */
int32_t sis_peek_reaction_session(const uint8_t *key, size_t key_len, const char *pickle, const char *message_id, const char *reactor_id, const char *ct_b64, int32_t olm_type, uint8_t *out, size_t out_cap, size_t *out_len);

/** Pre-key message (olm_type 0) from a peer with no stored session: inbound session on a copy of the account pickle. */
int32_t sis_peek_inbound(const uint8_t *key, size_t key_len, const char *account_pickle, const char *identity_key, const char *message_id, const char *conversation_id, const char *ct_b64, int32_t olm_type, uint8_t *out, size_t out_cap, size_t *out_len);

/** Decrypts a group message (ct: "<session id>:<base64>") with a copy of its session. stored: the store's meta value group_in:<session id>, or what sis_peek_group_key wrote. 4 also when the session belongs to another group or member. reactor_id NULL for a message; else ct is a reaction and out gets its emoji. */
int32_t sis_peek_group(const uint8_t *key, size_t key_len, const char *stored, const char *conversation_id, const char *sender_id, const char *message_id, const char *reactor_id, const char *ct, uint8_t *out, size_t out_cap, size_t *out_len);

/** Opens the group session key that came in the same push (key_ct_b64, olm_type 0 or 1), with a copy of the Olm session with the sender (identity_key NULL) or of the account (identity_key: the sender's; type 0). Writes a value for sis_peek_group's stored; its pickle is locked with key. */
int32_t sis_peek_group_key(const uint8_t *key, size_t key_len, const char *pickle, const char *identity_key, const char *conversation_id, const char *sender_id, const char *ct, const char *key_ct_b64, int32_t olm_type, uint8_t *out, size_t out_cap, size_t *out_len);

/** The notification words of a message that is not a text (content: an envelope of code 7, or the same shape read from the store; turkish: 0 English, else Turkish). */
int32_t sis_notice_text(const char *content, const char *message_id, int32_t turkish, uint8_t *out, size_t out_cap, size_t *out_len);

/** Opens the locked notification picture of a photo or video in memory with the key inside content; *video is 1 for a video's cover. 3: the bytes do not open; 4: this kind has no picture. */
int32_t sis_notice_picture(const char *content, const char *message_id, const uint8_t *sealed, size_t sealed_len, uint8_t *out, size_t out_cap, size_t *out_len, int32_t *video);
