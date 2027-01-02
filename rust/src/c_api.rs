// Plain C entry that the iPhone notification extension (Swift) will call later.
use crate::api::chat_file_crypto::{chat_file_open, ChatFilePart};
use crate::api::megolm::GroupInbound;
use crate::api::olm::{olm_pre_key_session_id, OlmAccount, OlmCiphertext, OlmSession};

/// Olm round trip through the same wrapper Dart uses: returns 0 when "hi" encrypted by one account decrypts on another, else the number of the failing step (1..5).
#[no_mangle]
pub extern "C" fn sis_olm_selftest() -> i32 {
    let alice = OlmAccount::new();
    let mut bob = OlmAccount::new();

    let otk = match bob.generate_one_time_key() {
        Ok(key) => key,
        Err(_) => return 1,
    };
    let mut session = match alice.create_outbound_session(bob.identity_key(), otk) {
        Ok(s) => s,
        Err(_) => return 2,
    };
    let ciphertext: OlmCiphertext = match session.encrypt(b"hi".to_vec()) {
        Ok(c) => c,
        Err(_) => return 3,
    };
    let inbound = match bob.create_inbound_session(alice.identity_key(), ciphertext) {
        Ok(i) => i,
        Err(_) => return 4,
    };
    if inbound.plaintext != b"hi" {
        return 5;
    }
    0
}

/// Wipe the buffer by overwriting it with zeros.
pub(crate) fn wipe(buf: &mut [u8]) {
    for i in buf.iter_mut() {
        unsafe { std::ptr::write_volatile(i, 0); }
    }
    std::sync::atomic::compiler_fence(std::sync::atomic::Ordering::SeqCst);
}

/// Convert a C string to an Option<&str>.
unsafe fn cstr<'a>(p: *const std::os::raw::c_char) -> Option<&'a str> {
    if p.is_null() {
        None
    } else {
        std::ffi::CStr::from_ptr(p).to_str().ok()
    }
}

/// Overwrite every string inside a parsed JSON value with zeros (object keys are not secret).
pub(crate) fn wipe_value(v: &mut serde_json::Value) {
    match v {
        serde_json::Value::String(s) => {
            let mut bytes = std::mem::take(s).into_bytes();
            wipe(&mut bytes);
        }
        serde_json::Value::Array(a) => a.iter_mut().for_each(wipe_value),
        serde_json::Value::Object(m) => m.iter_mut().for_each(|(_, x)| wipe_value(x)),
        _ => {}
    }
}

/// Extract the "t" field from a JSON envelope; every other copy of the plaintext made here is wiped.
fn envelope_text(plaintext: &[u8], message_id: &str) -> Option<String> {
    let mut json: serde_json::Value = serde_json::from_slice(plaintext).ok()?;
    let ok = json.get("v").and_then(|v| v.as_i64()) == Some(1) && json.get("i").and_then(|i| i.as_str()) == Some(message_id);
    let text = if ok {
        match json.get_mut("t").map(std::mem::take) {
            Some(serde_json::Value::String(s)) => Some(s),
            _ => None,
        }
    } else {
        None
    };
    wipe_value(&mut json);
    text
}

/// Extract the "e" field of a reaction envelope (v==1, k=="r", i==message_id, u==reactor_id); every other copy made here is wiped.
fn envelope_emoji(plaintext: &[u8], message_id: &str, reactor_id: &str) -> Option<String> {
    let mut json: serde_json::Value = serde_json::from_slice(plaintext).ok()?;
    let ok = json.get("v").and_then(|v| v.as_i64()) == Some(1) && json.get("k").and_then(|k| k.as_str()) == Some("r") && json.get("i").and_then(|i| i.as_str()) == Some(message_id) && json.get("u").and_then(|u| u.as_str()) == Some(reactor_id);
    let text = if ok {
        match json.get_mut("e").map(std::mem::take) {
            // Same rule as Dart decodeReactionEnvelope: non-empty and at most 64 UTF-8 bytes; a refused emoji is wiped.
            Some(serde_json::Value::String(s)) if !s.is_empty() && s.len() <= 64 => Some(s),
            Some(serde_json::Value::String(s)) => {
                let mut bytes = s.into_bytes();
                wipe(&mut bytes);
                None
            }
            _ => None,
        }
    } else {
        None
    };
    wipe_value(&mut json);
    text
}

/// False when the envelope names another chat than [conversation_id] (one that names none is from a version that did not say; no [conversation_id]: not asked).
fn names_chat(plaintext: &[u8], conversation_id: Option<&str>) -> bool {
    let Some(chat) = conversation_id else { return true };
    let Ok(mut json) = serde_json::from_slice::<serde_json::Value>(plaintext) else { return true };
    let ok = match json.get("g") {
        None | Some(serde_json::Value::Null) => true,
        Some(g) => g.as_str() == Some(chat),
    };
    wipe_value(&mut json);
    ok
}

/// Finish processing a decrypted message: a text gives 0 and its text, any other kind gives 7 and its whole envelope (see notice.rs).
fn finish(mut plain: Vec<u8>, message_id: &str, conversation_id: Option<&str>, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    if !names_chat(&plain, conversation_id) {
        wipe(&mut plain);
        return 4;
    }
    if crate::notice::of(&plain, message_id, false).is_some_and(|n| n.rich) {
        let code = put(&plain, out, out_cap, out_len);
        wipe(&mut plain);
        return if code == 0 { 7 } else { code };
    }
    let text = envelope_text(&plain, message_id);
    wipe(&mut plain);
    let Some(text) = text else { return 4 };
    let mut bytes = text.into_bytes();
    if bytes.len() > out_cap {
        wipe(&mut bytes);
        return 5;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len());
        *out_len = bytes.len();
    }
    wipe(&mut bytes);
    0
}

/// Copies [bytes] to the caller's buffer: 0, or 5 when it is too small.
fn put(bytes: &[u8], out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    if bytes.len() > out_cap {
        return 5;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len());
        *out_len = bytes.len();
    }
    0
}

/// Guard a function call to catch panics.
fn guarded(f: impl FnOnce() -> i32) -> i32 {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)).unwrap_or(6)
}

/// Finish processing a decrypted reaction: the emoji, bound to message_id and reactor_id.
fn finish_emoji(mut plain: Vec<u8>, message_id: &str, reactor_id: &str, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    let text = envelope_emoji(&plain, message_id, reactor_id);
    wipe(&mut plain);
    let Some(text) = text else { return 4 };
    let mut bytes = text.into_bytes();
    if bytes.len() > out_cap {
        wipe(&mut bytes);
        return 5;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len());
        *out_len = bytes.len();
    }
    wipe(&mut bytes);
    0
}

/// Session id inside a pre-key message (olm_type 0), written to out as UTF-8 (not NUL terminated). Codes above.
#[no_mangle]
pub unsafe extern "C" fn sis_peek_prekey_session_id(ct_b64: *const std::os::raw::c_char, olm_type: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if olm_type != 0 {
            return 1;
        }
        if out.is_null() || out_len.is_null() {
            return 1;
        }
        let Some(ct_b64) = cstr(ct_b64) else { return 1 };
        let Ok(body) = vodozemac::base64_decode(ct_b64) else { return 1 };
        let result = olm_pre_key_session_id(OlmCiphertext { message_type: 0, body });
        let Ok(session_id) = result else { return 3 };
        let session_id_bytes = session_id.as_bytes();
        if session_id_bytes.len() > out_cap {
            return 5;
        }
        std::ptr::copy_nonoverlapping(session_id_bytes.as_ptr(), out, session_id_bytes.len());
        *out_len = session_id_bytes.len();
        0
    })
}

/// Decrypts an Olm message with a COPY of a stored session (the pickle) and returns the text of the envelope; nothing is saved anywhere. 4 when it names another chat than [conversation_id] (null: not asked).
#[no_mangle]
pub unsafe extern "C" fn sis_peek_session(key: *const u8, key_len: usize, pickle: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, conversation_id: *const std::os::raw::c_char, ct_b64: *const std::os::raw::c_char, olm_type: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if olm_type != 0 && olm_type != 1 {
            return 1;
        }
        if out.is_null() || out_len.is_null() || key.is_null() {
            return 1;
        }
        let Some(pickle) = cstr(pickle) else { return 1 };
        let Some(message_id) = cstr(message_id) else { return 1 };
        let Some(ct_b64) = cstr(ct_b64) else { return 1 };
        if key_len != 32 {
            return 1;
        }
        let mut key_vec = std::slice::from_raw_parts(key, key_len).to_vec();
        let mut body = match vodozemac::base64_decode(ct_b64) {
            Ok(b) => b,
            Err(_) => {
                wipe(&mut key_vec);
                return 1;
            }
        };
        let mut session = match OlmSession::from_pickle(pickle.to_string(), std::mem::take(&mut key_vec)) {
            Ok(s) => s,
            Err(_) => {
                wipe(&mut key_vec);
                wipe(&mut body);
                return 2;
            }
        };
        wipe(&mut key_vec);
        let plain = match session.decrypt(OlmCiphertext { message_type: olm_type as u32, body }) {
            Ok(p) => p,
            Err(_) => return 3
        };
        finish(plain, message_id, cstr(conversation_id), out, out_cap, out_len)
    })
}

/// Like sis_peek_session, for a reaction: returns the emoji of the reaction envelope (bound to message_id and reactor_id); nothing is saved anywhere.
#[no_mangle]
pub unsafe extern "C" fn sis_peek_reaction_session(key: *const u8, key_len: usize, pickle: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, reactor_id: *const std::os::raw::c_char, ct_b64: *const std::os::raw::c_char, olm_type: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if olm_type != 0 && olm_type != 1 {
            return 1;
        }
        if out.is_null() || out_len.is_null() || key.is_null() {
            return 1;
        }
        let Some(pickle) = cstr(pickle) else { return 1 };
        let Some(message_id) = cstr(message_id) else { return 1 };
        let Some(reactor_id) = cstr(reactor_id) else { return 1 };
        let Some(ct_b64) = cstr(ct_b64) else { return 1 };
        if key_len != 32 {
            return 1;
        }
        let mut key_vec = std::slice::from_raw_parts(key, key_len).to_vec();
        let mut body = match vodozemac::base64_decode(ct_b64) {
            Ok(b) => b,
            Err(_) => {
                wipe(&mut key_vec);
                return 1;
            }
        };
        let mut session = match OlmSession::from_pickle(pickle.to_string(), std::mem::take(&mut key_vec)) {
            Ok(s) => s,
            Err(_) => {
                wipe(&mut key_vec);
                wipe(&mut body);
                return 2;
            }
        };
        wipe(&mut key_vec);
        let plain = match session.decrypt(OlmCiphertext { message_type: olm_type as u32, body }) {
            Ok(p) => p,
            Err(_) => return 3
        };
        finish_emoji(plain, message_id, reactor_id, out, out_cap, out_len)
    })
}

/// Pre-key message from a peer with no stored session: makes the inbound session on a COPY of the account (the pickle); nothing is saved anywhere.
#[no_mangle]
pub unsafe extern "C" fn sis_peek_inbound(key: *const u8, key_len: usize, account_pickle: *const std::os::raw::c_char, identity_key: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, conversation_id: *const std::os::raw::c_char, ct_b64: *const std::os::raw::c_char, olm_type: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if olm_type != 0 {
            return 1;
        }
        if out.is_null() || out_len.is_null() || key.is_null() {
            return 1;
        }
        let Some(account_pickle) = cstr(account_pickle) else { return 1 };
        let Some(identity_key) = cstr(identity_key) else { return 1 };
        let Some(message_id) = cstr(message_id) else { return 1 };
        let Some(ct_b64) = cstr(ct_b64) else { return 1 };
        if key_len != 32 {
            return 1;
        }
        let mut key_vec = std::slice::from_raw_parts(key, key_len).to_vec();
        let mut body = match vodozemac::base64_decode(ct_b64) {
            Ok(b) => b,
            Err(_) => {
                wipe(&mut key_vec);
                return 1;
            }
        };
        let mut account = match OlmAccount::from_pickle(account_pickle.to_string(), std::mem::take(&mut key_vec)) {
            Ok(a) => a,
            Err(_) => {
                wipe(&mut key_vec);
                wipe(&mut body);
                return 2;
            }
        };
        wipe(&mut key_vec);
        let inbound = match account.create_inbound_session(identity_key.to_string(), OlmCiphertext { message_type: 0, body }) {
            Ok(i) => i,
            Err(_) => return 3
        };
        finish(inbound.plaintext, message_id, cstr(conversation_id), out, out_cap, out_len)
    })
}

/// What opens the messages of one group session, as the app's store keeps it (drift_group_engine.dart, meta key group_in:<session id>); the pickle is locked with the pickle key.
struct GroupHeld {
    conversation: String,
    sender: String,
    pickle: String,
}

impl GroupHeld {
    fn read(json: &str) -> Option<GroupHeld> {
        let v: serde_json::Value = serde_json::from_str(json).ok()?;
        let s = |name: &str| v.get(name).and_then(|x| x.as_str()).map(str::to_string);
        Some(GroupHeld { conversation: s("c")?, sender: s("u")?, pickle: s("p")? })
    }
}

/// Decrypts a group message ("<session id>:<base64>") with a COPY of its session. [stored] is the store's JSON for that session, or what sis_peek_group_key made. 4 when the session belongs to another group or member than the push says. With [reactor_id] (not null) it is a reaction, and out gets its emoji.
#[no_mangle]
pub unsafe extern "C" fn sis_peek_group(key: *const u8, key_len: usize, stored: *const std::os::raw::c_char, conversation_id: *const std::os::raw::c_char, sender_id: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, reactor_id: *const std::os::raw::c_char, ct: *const std::os::raw::c_char, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if out.is_null() || out_len.is_null() || key.is_null() || key_len != 32 {
            return 1;
        }
        let (Some(stored), Some(conversation_id), Some(sender_id), Some(message_id), Some(ct)) =
            (cstr(stored), cstr(conversation_id), cstr(sender_id), cstr(message_id), cstr(ct)) else { return 1 };
        let Some((session_id, body)) = ct.split_once(':') else { return 1 };
        let Ok(body) = vodozemac::base64_decode(body) else { return 1 };
        let Some(held) = GroupHeld::read(stored) else { return 2 };
        if held.conversation != conversation_id || held.sender != sender_id {
            return 4;
        }
        let Ok(mut session) = GroupInbound::from_pickle(held.pickle, std::slice::from_raw_parts(key, key_len).to_vec()) else { return 2 };
        if session.session_id() != session_id {
            return 4;
        }
        let Ok(plain) = session.decrypt(body) else { return 3 };
        if reactor_id.is_null() {
            return finish(plain.plaintext, message_id, Some(conversation_id), out, out_cap, out_len);
        }
        let Some(reactor_id) = cstr(reactor_id) else { return 1 };
        finish_emoji(plain.plaintext, message_id, reactor_id, out, out_cap, out_len)
    })
}

/// The key of a group session as its maker locked it for this phone (group_locker.dart _shareOf), opened with a COPY of the Olm session with the maker ([identity_key] null, [pickle] of that session), or of the account ([identity_key] of the maker's phone, [pickle] of the account, olm_type 0). It must name [ct]'s session, [conversation_id] and [sender_id]. Writes what sis_peek_group takes as stored.
#[no_mangle]
pub unsafe extern "C" fn sis_peek_group_key(key: *const u8, key_len: usize, pickle: *const std::os::raw::c_char, identity_key: *const std::os::raw::c_char, conversation_id: *const std::os::raw::c_char, sender_id: *const std::os::raw::c_char, ct: *const std::os::raw::c_char, key_ct_b64: *const std::os::raw::c_char, olm_type: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if out.is_null() || out_len.is_null() || key.is_null() || key_len != 32 || (olm_type != 0 && olm_type != 1) {
            return 1;
        }
        let (Some(pickle), Some(conversation_id), Some(sender_id), Some(ct), Some(key_ct)) =
            (cstr(pickle), cstr(conversation_id), cstr(sender_id), cstr(ct), cstr(key_ct_b64)) else { return 1 };
        let Some((session_id, _)) = ct.split_once(':') else { return 1 };
        let Ok(body) = vodozemac::base64_decode(key_ct) else { return 1 };
        let message = OlmCiphertext { message_type: olm_type as u32, body };
        let secret = || std::slice::from_raw_parts(key, key_len).to_vec();
        let opened = if identity_key.is_null() {
            let Ok(mut session) = OlmSession::from_pickle(pickle.to_string(), secret()) else { return 2 };
            session.decrypt(message)
        } else {
            let Some(identity_key) = cstr(identity_key) else { return 1 };
            if olm_type != 0 {
                return 1;
            }
            let Ok(mut account) = OlmAccount::from_pickle(pickle.to_string(), secret()) else { return 2 };
            account.create_inbound_session(identity_key.to_string(), message).map(|i| i.plaintext)
        };
        let Ok(mut plain) = opened else { return 3 };
        let share = serde_json::from_slice::<serde_json::Value>(&plain).ok();
        wipe(&mut plain);
        let Some(mut share) = share else { return 4 };
        let says = |name: &str, value: &str| share.get(name).and_then(|x| x.as_str()) == Some(value);
        let ok = share.get("v").and_then(|v| v.as_i64()) == Some(1) && says("gs", session_id) && says("g", conversation_id) && says("u", sender_id);
        let session = share.get("k").and_then(|k| k.as_str()).filter(|_| ok).and_then(|k| GroupInbound::import(k.to_string()).ok());
        wipe_value(&mut share);
        let Some(session) = session.filter(|s| s.session_id() == session_id) else { return 4 };
        let Ok(pickle) = session.pickle(secret()) else { return 2 };
        put(serde_json::json!({"c": conversation_id, "u": sender_id, "p": pickle}).to_string().as_bytes(), out, out_cap, out_len)
    })
}

/// The notification words of a message that is not a text. [content] is the envelope sis_peek_session gave with code 7, or the same shape built from the phone's store.
#[no_mangle]
pub unsafe extern "C" fn sis_notice_text(content: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, turkish: i32, out: *mut u8, out_cap: usize, out_len: *mut usize) -> i32 {
    guarded(|| {
        if out.is_null() || out_len.is_null() {
            return 1;
        }
        let Some(content) = cstr(content) else { return 1 };
        let Some(message_id) = cstr(message_id) else { return 1 };
        match crate::notice::of(content.as_bytes(), message_id, turkish != 0) {
            Some(n) if n.rich => put(n.text.as_bytes(), out, out_cap, out_len),
            _ => 4,
        }
    })
}

/// Opens the locked notification picture of a photo or a video in memory with the key inside [content]; *video is 1 for a video's cover. 3 when the bytes do not open: another key or file, changed or cut.
#[no_mangle]
pub unsafe extern "C" fn sis_notice_picture(content: *const std::os::raw::c_char, message_id: *const std::os::raw::c_char, sealed: *const u8, sealed_len: usize, out: *mut u8, out_cap: usize, out_len: *mut usize, video: *mut i32) -> i32 {
    guarded(|| {
        if sealed.is_null() || out.is_null() || out_len.is_null() || video.is_null() {
            return 1;
        }
        let Some(content) = cstr(content) else { return 1 };
        let Some(message_id) = cstr(message_id) else { return 1 };
        let Some(n) = crate::notice::of(content.as_bytes(), message_id, false) else { return 4 };
        let Some(key) = n.picture_key() else { return 4 };
        let sealed = std::slice::from_raw_parts(sealed, sealed_len).to_vec();
        let Ok(mut plain) = chat_file_open(key, ChatFilePart::Notice, sealed) else { return 3 };
        let code = put(&plain, out, out_cap, out_len);
        wipe(&mut plain);
        *video = n.video as i32;
        code
    })
}

#[cfg(test)]
mod tests {
    use super::guarded;

    // Group H (owed): a panic inside a C API call must come back as code 6, never unwind across the C boundary.
    #[test]
    fn a_panic_inside_the_guard_returns_6() {
        assert_eq!(guarded(|| panic!("boom inside the C API")), 6);
    }

    #[test]
    fn a_panic_with_a_non_string_payload_returns_6() {
        assert_eq!(guarded(|| std::panic::panic_any(42_u8)), 6);
    }

    #[test]
    fn without_a_panic_the_code_passes_through() {
        for code in [0, 1, 2, 3, 4, 5] {
            assert_eq!(guarded(move || code), code);
        }
    }
}
