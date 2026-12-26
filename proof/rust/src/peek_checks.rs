//! The notification peeks of rust/src/c_api.rs (the iPhone extension's), over
//! every combination of a bounded set: the chat, sender, message id and
//! session a push names against the ones the message and key were made for.
use crate::api::megolm::GroupOutbound;
use crate::api::olm::OlmAccount;
use crate::c_api::{sis_peek_group, sis_peek_group_key, sis_peek_inbound, sis_peek_session};
use serde_json::json;
use std::ffi::CString;
use std::ptr;

const KEY: [u8; 32] = [7; 32];
const IDS: [&str; 2] = ["33333333-3333-4333-8333-333333333333", "34343434-3333-4333-8333-333333333333"];
const CHATS: [&str; 2] = ["44444444-4444-4444-8444-444444444444", "45454545-4444-4444-8444-444444444444"];
const USERS: [&str; 2] = ["ana", "eve"];

fn c(s: &str) -> CString {
    CString::new(s).unwrap()
}

fn out(f: impl FnOnce(*mut u8, usize, *mut usize) -> i32) -> Result<String, i32> {
    let (mut buf, mut len) = (vec![0u8; 8192], 0usize);
    let code = f(buf.as_mut_ptr(), buf.len(), &mut len);
    if code == 0 || code == 7 {
        Ok(String::from_utf8(buf[..len].to_vec()).unwrap())
    } else {
        assert!(buf.iter().all(|b| *b == 0), "nothing written on a refusal");
        Err(code)
    }
}

fn envelope(id: &str, chat: &str, text: &str) -> Vec<u8> {
    json!({"v": 1, "i": id, "g": chat, "t": text}).to_string().into_bytes()
}

#[test]
fn a_group_message_opens_only_as_its_senders_in_its_chat_under_its_id() {
    let mut sessions = [GroupOutbound::new(), GroupOutbound::new()];
    let mut tried = 0;
    for made_chat in CHATS {
        for made_by in USERS {
            let held = sessions[0].inbound();
            let stored = json!({"c": made_chat, "u": made_by, "p": held.pickle(KEY.to_vec()).unwrap()}).to_string();
            for (si, s) in sessions.iter_mut().enumerate() {
                let body = vodozemac::base64_encode(s.encrypt(envelope(IDS[0], made_chat, "hello")));
                let ct = format!("{}:{body}", s.session_id());
                for chat in CHATS {
                    for sender in USERS {
                        for id in IDS {
                            let got = out(|o, cap, len| unsafe {
                                sis_peek_group(KEY.as_ptr(), 32, c(&stored).as_ptr(), c(chat).as_ptr(), c(sender).as_ptr(), c(id).as_ptr(), ptr::null(), c(&ct).as_ptr(), o, cap, len)
                            });
                            let right = si == 0 && chat == made_chat && sender == made_by && id == IDS[0];
                            assert_eq!(got.is_ok(), right, "{made_chat} {made_by} {si} {chat} {sender} {id}");
                            if let Ok(t) = got {
                                assert_eq!(t, "hello");
                            }
                            tried += 1;
                        }
                    }
                }
            }
        }
    }
    assert_eq!(tried, 2 * 2 * 2 * 2 * 2 * 2);
}

#[test]
fn a_group_key_in_a_push_is_taken_only_for_what_it_names() {
    let maker = OlmAccount::new();
    let mut me = OlmAccount::new();
    let s = GroupOutbound::new();
    let other = GroupOutbound::new();
    let ct = |g: &GroupOutbound| format!("{}:AAAA", g.session_id());
    let mut tried = 0;
    for gs in [s.session_id(), other.session_id()] {
        for g in CHATS {
            for u in USERS {
                let otk = me.generate_one_time_key().unwrap();
                let mut out_session = maker.create_outbound_session(me.identity_key(), otk).unwrap();
                let share = json!({"v": 1, "gs": gs, "g": g, "u": u, "sk": maker.ed25519_key(), "k": s.inbound().export_at(0).unwrap()});
                let sealed = out_session.encrypt(share.to_string().into_bytes()).unwrap();
                assert_eq!(sealed.message_type, 0);
                let account = me.pickle(KEY.to_vec()).unwrap();
                for chat in CHATS {
                    for sender in USERS {
                        let got = out(|o, cap, len| unsafe {
                            sis_peek_group_key(KEY.as_ptr(), 32, c(&account).as_ptr(), c(&maker.identity_key()).as_ptr(), c(chat).as_ptr(), c(sender).as_ptr(), c(&ct(&s)).as_ptr(), c(&vodozemac::base64_encode(&sealed.body)).as_ptr(), 0, o, cap, len)
                        });
                        let right = gs == s.session_id() && g == chat && u == sender;
                        assert_eq!(got.is_ok(), right, "{gs} {g} {u} {chat} {sender}");
                        if let Ok(stored) = got {
                            let v: serde_json::Value = serde_json::from_str(&stored).unwrap();
                            assert_eq!(v["c"], chat);
                            assert_eq!(v["u"], sender);
                        }
                        tried += 1;
                    }
                }
            }
        }
    }
    assert_eq!(tried, 2 * 2 * 2 * 2 * 2);
}

#[test]
fn a_private_message_opens_only_under_its_id_and_chat() {
    let alice = OlmAccount::new();
    let mut bob = OlmAccount::new();
    let otk = bob.generate_one_time_key().unwrap();
    let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
    let first = a.encrypt(b"x".to_vec()).unwrap();
    let mut b = bob.create_inbound_session(alice.identity_key(), first).unwrap().session;
    let _ = b.encrypt(b"y".to_vec()).unwrap();
    let mut tried = 0;
    for made in IDS {
        for made_chat in CHATS {
            let m = a.encrypt(envelope(made, made_chat, "hi")).unwrap();
            let pickle = b.pickle(KEY.to_vec()).unwrap();
            let body = vodozemac::base64_encode(&m.body);
            for id in IDS {
                for chat in [Some(CHATS[0]), Some(CHATS[1]), None] {
                    let chat_c = chat.map(c);
                    let chat_p = chat_c.as_ref().map_or(ptr::null(), |x| x.as_ptr());
                    let got = out(|o, cap, len| unsafe {
                        sis_peek_session(KEY.as_ptr(), 32, c(&pickle).as_ptr(), c(id).as_ptr(), chat_p, c(&body).as_ptr(), m.message_type as i32, o, cap, len)
                    });
                    let right = id == made && chat.is_none_or(|x| x == made_chat);
                    assert_eq!(got.is_ok(), right, "{made} {made_chat} {id} {chat:?}");
                    tried += 1;
                }
            }
            // the app itself then opens it once
            assert!(b.decrypt(m).is_ok());
        }
    }
    assert_eq!(tried, 2 * 2 * 2 * 3);
}

#[test]
fn a_first_message_opens_only_under_its_id_and_chat() {
    let mut tried = 0;
    for made_chat in CHATS {
        for id in IDS {
            for chat in [Some(CHATS[0]), Some(CHATS[1]), None] {
                let alice = OlmAccount::new();
                let mut bob = OlmAccount::new();
                let otk = bob.generate_one_time_key().unwrap();
                let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
                let m = a.encrypt(envelope(IDS[0], made_chat, "hi")).unwrap();
                assert_eq!(m.message_type, 0);
                let account = bob.pickle(KEY.to_vec()).unwrap();
                let body = vodozemac::base64_encode(&m.body);
                let chat_c = chat.map(c);
                let chat_p = chat_c.as_ref().map_or(ptr::null(), |x| x.as_ptr());
                let got = out(|o, cap, len| unsafe {
                    sis_peek_inbound(KEY.as_ptr(), 32, c(&account).as_ptr(), c(&alice.identity_key()).as_ptr(), c(id).as_ptr(), chat_p, c(&body).as_ptr(), 0, o, cap, len)
                });
                let right = id == IDS[0] && chat.is_none_or(|x| x == made_chat);
                assert_eq!(got.is_ok(), right, "{made_chat} {id} {chat:?}");
                tried += 1;
            }
        }
    }
    assert_eq!(tried, 2 * 2 * 3);
}
