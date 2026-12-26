// A locked group message and its session key, as the iPhone extension opens them through the C API.
use crate::api::megolm::GroupOutbound;
use crate::api::olm::{OlmAccount, OlmCiphertext};
use crate::c_api::{sis_peek_group, sis_peek_group_key};
use serde_json::json;
use std::ffi::{CStr, CString};
use std::ptr;

const PICKLE: [u8; 32] = [7; 32];
const ID: &str = "33333333-3333-4333-8333-333333333333";
const G: &str = "44444444-4444-4444-8444-444444444444";
const ANN: &str = "55555555-5555-4555-8555-555555555555";
const CAT: &str = "66666666-6666-4666-8666-666666666666";

fn c(s: &str) -> CString {
    CString::new(s).unwrap()
}

fn done(code: i32, buf: &[u8], len: usize) -> Result<String, i32> {
    if code == 0 || code == 7 {
        return Ok(String::from_utf8(buf[..len].to_vec()).unwrap());
    }
    assert!(buf.iter().all(|b| *b == 0), "nothing is written on a refusal");
    Err(code)
}

fn message(stored: &str, group: &str, sender: &str, reactor: Option<&str>, ct: &str) -> Result<String, i32> {
    let (mut buf, mut len) = (vec![0u8; 4096], 0);
    let reactor = reactor.map(c);
    let r = reactor.as_ref().map_or(ptr::null(), |r: &CString| (r as &CStr).as_ptr());
    let code = unsafe { sis_peek_group(PICKLE.as_ptr(), 32, c(stored).as_ptr(), c(group).as_ptr(), c(sender).as_ptr(), c(ID).as_ptr(), r, c(ct).as_ptr(), buf.as_mut_ptr(), buf.len(), &mut len) };
    done(code, &buf, len)
}

/// The share opened with [pickle]: an account's when [identity] is given, else a session's.
fn share(pickle: &str, identity: Option<&str>, group: &str, sender: &str, ct: &str, sealed: &OlmCiphertext) -> Result<String, i32> {
    let (mut buf, mut len) = (vec![0u8; 4096], 0);
    let identity = identity.map(c);
    let i = identity.as_ref().map_or(ptr::null(), |i: &CString| (i as &CStr).as_ptr());
    let code = unsafe { sis_peek_group_key(PICKLE.as_ptr(), 32, c(pickle).as_ptr(), i, c(group).as_ptr(), c(sender).as_ptr(), c(ct).as_ptr(), c(&vodozemac::base64_encode(&sealed.body)).as_ptr(), sealed.message_type as i32, buf.as_mut_ptr(), buf.len(), &mut len) };
    done(code, &buf, len)
}

fn say(out: &mut GroupOutbound, words: serde_json::Value) -> String {
    format!("{}:{}", out.session_id(), vodozemac::base64_encode(out.encrypt(words.to_string().into_bytes())))
}

fn stored(out: &GroupOutbound, group: &str, sender: &str) -> String {
    json!({"c": group, "u": sender, "p": out.inbound().pickle(PICKLE.to_vec()).unwrap()}).to_string()
}

#[test]
fn a_group_message_opens_only_as_its_senders_in_its_group() {
    let mut out = GroupOutbound::new();
    let held = stored(&out, G, ANN);
    let ct = say(&mut out, json!({"v": 1, "i": ID, "t": "words"}));
    assert_eq!(message(&held, G, ANN, None, &ct).as_deref(), Ok("words"));
    assert_eq!(message(&held, G, ANN, None, &ct).as_deref(), Ok("words"), "as often as asked");
    assert_eq!(message(&held, G, CAT, None, &ct), Err(4), "another member");
    assert_eq!(message(&held, ANN, ANN, None, &ct), Err(4), "another group");
    let (_, body) = ct.split_once(':').unwrap();
    assert_eq!(message(&held, G, ANN, None, &format!("{}:{body}", GroupOutbound::new().session_id())), Err(4), "another session's name");
    let mut other = GroupOutbound::new();
    let forged = say(&mut other, json!({"v": 1, "i": ID, "t": "words"}));
    let forged = format!("{}:{}", out.session_id(), forged.split_once(':').unwrap().1);
    assert_eq!(message(&held, G, ANN, None, &forged), Err(3), "another session's message");
    let elsewhere = say(&mut out, json!({"v": 1, "i": "another-id", "t": "words"}));
    assert_eq!(message(&held, G, ANN, None, &elsewhere), Err(4), "another message's words");
    assert_eq!(message("{}", G, ANN, None, &ct), Err(2));
    assert_eq!(message(&held, G, ANN, None, body), Err(1), "no session named");
}

#[test]
fn a_photo_gives_its_envelope_and_a_reaction_its_emoji() {
    let mut out = GroupOutbound::new();
    let held = stored(&out, G, ANN);
    let photo = json!({"v": 2, "i": ID, "t": "", "k": "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA="});
    let ct = say(&mut out, photo.clone());
    assert_eq!(message(&held, G, ANN, None, &ct), Ok(photo.to_string()));
    let ct = say(&mut out, json!({"v": 1, "k": "r", "i": ID, "u": ANN, "e": "👍"}));
    assert_eq!(message(&held, G, ANN, Some(ANN), &ct).as_deref(), Ok("👍"));
    assert_eq!(message(&held, G, ANN, Some(CAT), &ct), Err(4), "another person's reaction");
    assert_eq!(message(&held, G, ANN, None, &ct), Err(4), "a reaction is no message");
}

#[test]
fn the_key_that_came_along_opens_the_first_message_of_a_session() {
    let mut out = GroupOutbound::new();
    let own = out.inbound().export_at(0).unwrap();
    let ct = say(&mut out, json!({"v": 1, "i": ID, "t": "words"}));
    let share_of = |session: &str, group: &str, maker: &str| json!({"v": 1, "gs": session, "g": group, "u": maker, "sk": "x", "k": own}).to_string().into_bytes();
    let good = share_of(&out.session_id(), G, ANN);

    let ann = OlmAccount::new();
    let mut bob = OlmAccount::new();
    let otk = bob.generate_one_time_key().unwrap();
    let account = bob.pickle(PICKLE.to_vec()).unwrap();
    let mut a = ann.create_outbound_session(bob.identity_key(), otk).unwrap();
    let first = a.encrypt(good.clone()).unwrap();
    let held = share(&account, Some(&ann.identity_key()), G, ANN, &ct, &first).unwrap();
    assert_eq!(message(&held, G, ANN, None, &ct).as_deref(), Ok("words"), "with the first message of an Olm session");
    assert_eq!(share(&account, Some(&OlmAccount::new().identity_key()), G, ANN, &ct, &first), Err(3), "not hers");

    let session = bob.create_inbound_session(ann.identity_key(), first).unwrap().session.pickle(PICKLE.to_vec()).unwrap();
    let next = a.encrypt(good).unwrap();
    for _ in 0..2 {
        let held = share(&session, None, G, ANN, &ct, &next).unwrap();
        assert_eq!(message(&held, G, ANN, None, &ct).as_deref(), Ok("words"), "with a copy of the running session, twice");
    }
    assert_eq!(share(&session, None, ANN, ANN, &ct, &next), Err(4), "another group's push");
    assert_eq!(share(&session, None, G, CAT, &ct, &next), Err(4), "another sender's push");
    let mut other = GroupOutbound::new();
    let foreign = say(&mut other, json!({"v": 1, "i": ID, "t": "words"}));
    assert_eq!(share(&session, None, G, ANN, &foreign, &next), Err(4), "another session's message");
    for bad in [
        share_of(&other.session_id(), G, ANN),
        share_of(&out.session_id(), CAT, ANN),
        share_of(&out.session_id(), G, CAT),
        json!({"v": 1, "i": ID, "t": "a chat message is no key"}).to_string().into_bytes(),
    ] {
        let sealed = a.encrypt(bad).unwrap();
        assert_eq!(share(&session, None, G, ANN, &ct, &sealed), Err(4));
    }
    // The key says one session, its bytes are another's.
    let sealed = a.encrypt(share_of(&other.session_id(), G, ANN)).unwrap();
    assert_eq!(share(&session, None, G, ANN, &foreign, &sealed), Err(4));
}
