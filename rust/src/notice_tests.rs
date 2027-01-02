// The notification words and picture of a locked message, as the iPhone extension gets them through the C API: real Olm messages, and the vectors Dart's noticeText is checked against too.
use crate::api::chat_file_crypto::{chat_file_lock, ChatFilePart};
use crate::api::olm::{OlmAccount, OlmCiphertext};
use crate::c_api::{sis_notice_picture, sis_notice_text, sis_peek_inbound, sis_peek_session};
use serde_json::{json, Value};
use std::ffi::CString;

const PICKLE: [u8; 32] = [7; 32];
const ID: &str = "33333333-3333-4333-8333-333333333333";
const PICTURE: &[u8] = b"\xff\xd8 a small picture";

fn c(s: &str) -> CString {
    CString::new(s).unwrap()
}

fn vectors() -> Vec<Value> {
    serde_json::from_str(include_str!("../../test/fixtures/locked_notice_vectors.json")).unwrap()
}

fn text(content: &str, id: &str, turkish: bool) -> Result<String, i32> {
    let mut buf = [0u8; 4096];
    let mut len = 0;
    let code = unsafe { sis_notice_text(c(content).as_ptr(), c(id).as_ptr(), turkish as i32, buf.as_mut_ptr(), buf.len(), &mut len) };
    if code == 0 { Ok(String::from_utf8(buf[..len].to_vec()).unwrap()) } else { Err(code) }
}

fn picture(content: &str, id: &str, sealed: &[u8], cap: usize) -> Result<(Vec<u8>, bool), i32> {
    let mut buf = vec![0u8; cap.max(1)];
    let (mut len, mut video) = (0, -1);
    let code = unsafe { sis_notice_picture(c(content).as_ptr(), c(id).as_ptr(), sealed.as_ptr(), sealed.len(), buf.as_mut_ptr(), cap, &mut len, &mut video) };
    if code == 0 { Ok((buf[..len].to_vec(), video == 1)) } else {
        assert!(buf.iter().all(|b| *b == 0), "nothing is written on a refusal");
        Err(code)
    }
}

fn locked(key: &Value, part: ChatFilePart) -> Vec<u8> {
    let key = vodozemac::base64_decode(key.as_str().unwrap()).unwrap();
    chat_file_lock(key, part, PICTURE.to_vec()).unwrap()
}

#[test]
fn every_kind_says_what_an_ordinary_one_says() {
    for v in vectors() {
        let e = v["envelope"].to_string();
        assert_eq!(text(&e, ID, false).as_deref(), Ok(v["en"].as_str().unwrap()), "{}", v["name"]);
        assert_eq!(text(&e, ID, true).as_deref(), Ok(v["tr"].as_str().unwrap()), "{}", v["name"]);
    }
}

#[test]
fn only_a_photo_and_a_video_have_a_picture() {
    for v in vectors() {
        let key = json!("AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=");
        let got = picture(&v["envelope"].to_string(), ID, &locked(&key, ChatFilePart::Notice), 256);
        let want = match v["picture"].as_str() {
            Some(kind) => Ok((PICTURE.to_vec(), kind == "video")),
            None => Err(4),
        };
        assert_eq!(got, want, "{}", v["name"]);
    }
}

#[test]
fn a_picture_that_is_not_this_messages_never_opens() {
    let photo = vectors()[0]["envelope"].clone();
    let e = photo.to_string();
    let good = locked(&photo["k"], ChatFilePart::Notice);
    assert!(picture(&e, ID, &good, 256).is_ok());
    assert_eq!(picture(&e, "another-id", &good, 256), Err(4));
    assert_eq!(picture(&e, ID, &locked(&photo["k"], ChatFilePart::Main), 256), Err(3), "the photo itself is not its picture");
    let other = json!("ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8=");
    assert_eq!(picture(&e, ID, &locked(&other, ChatFilePart::Notice), 256), Err(3), "another key");
    assert_eq!(picture(&e, ID, &good[..good.len() - 1], 256), Err(3), "cut");
    let mut changed = good.clone();
    changed[25] ^= 1;
    assert_eq!(picture(&e, ID, &changed, 256), Err(3), "changed");
    assert_eq!(picture(&e, ID, PICTURE, 256), Err(3), "a readable picture is not a locked one");
    assert_eq!(picture(&e, ID, &[], 256), Err(3));
    assert_eq!(picture(&e, ID, &good, PICTURE.len() - 1), Err(5));
    let mut short = photo.clone();
    short["k"] = json!("AAAA");
    assert_eq!(picture(&short.to_string(), ID, &good, 256), Err(4), "no key of 32 bytes");
}

#[test]
fn a_text_and_anything_unknown_have_no_notice() {
    let photo = vectors()[0]["envelope"].clone();
    assert_eq!(text(&photo.to_string(), "another-id", false), Err(4));
    for bad in [
        json!({"v": 1, "i": ID, "t": "words"}),
        json!({"v": 2, "i": ID, "t": "no kind and no key"}),
        json!({"v": 3, "i": ID, "t": "", "k": photo["k"]}),
        json!({"v": 2, "i": ID, "k": photo["k"]}),
        json!([1]),
    ] {
        assert_eq!(text(&bad.to_string(), ID, false), Err(4), "{bad}");
    }
    assert_eq!(text("not json", ID, false), Err(4));
    // What the store's own copy looks like: every field there, null when unused.
    let stored = json!({"v": 2, "i": ID, "t": "", "k": photo["k"], "f": null, "st": null, "al": null, "c": null, "loc": null, "p": null});
    assert_eq!(text(&stored.to_string(), ID, false).as_deref(), Ok("Photo"));
}

#[test]
fn a_message_opens_only_under_the_chat_it_names() {
    // What the envelope names, the chat of the push (null: not asked), the answer.
    for (named, pushed, code) in [
        (json!("c1"), Some("c1"), 0),
        (json!("c1"), Some("c2"), 4),
        (json!("c1"), None, 0),
        (json!(null), Some("c2"), 0),
        (json!(7), Some("c1"), 4),
    ] {
        for kind in [json!({"v": 1, "i": ID, "t": "words", "g": named}), json!({"v": 2, "i": ID, "t": "", "k": vectors()[0]["envelope"]["k"], "g": named})] {
            let rich = kind["v"] == 2;
            let alice = OlmAccount::new();
            let mut bob = OlmAccount::new();
            let otk = bob.generate_one_time_key().unwrap();
            let account = c(&bob.pickle(PICKLE.to_vec()).unwrap());
            let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
            let first: OlmCiphertext = a.encrypt(kind.to_string().into_bytes()).unwrap();
            let ct = c(&vodozemac::base64_encode(&first.body));
            let chat = pushed.map(c);
            let chat = chat.as_ref().map_or(std::ptr::null(), |s| s.as_ptr());
            let want = if code == 0 && rich { 7 } else { code };
            let (mut buf, mut len) = (vec![0u8; 4096], 0);
            let got = unsafe { sis_peek_inbound(PICKLE.as_ptr(), 32, account.as_ptr(), c(&alice.identity_key()).as_ptr(), c(ID).as_ptr(), chat, ct.as_ptr(), 0, buf.as_mut_ptr(), buf.len(), &mut len) };
            assert_eq!(got, want, "{kind} {pushed:?}");
            let session = bob.create_inbound_session(alice.identity_key(), first).unwrap().session;
            let pickle = c(&session.pickle(PICKLE.to_vec()).unwrap());
            let second = a.encrypt(kind.to_string().into_bytes()).unwrap();
            let ct = c(&vodozemac::base64_encode(&second.body));
            let got = unsafe { sis_peek_session(PICKLE.as_ptr(), 32, pickle.as_ptr(), c(ID).as_ptr(), chat, ct.as_ptr(), second.message_type as i32, buf.as_mut_ptr(), buf.len(), &mut len) };
            assert_eq!(got, want, "{kind} {pushed:?}");
        }
    }
}

#[test]
fn a_push_of_another_kind_gives_its_envelope_with_code_7_and_a_text_its_text() {
    for (plain, code, out) in [
        (vectors()[0]["envelope"].to_string(), 7, vectors()[0]["envelope"].to_string()),
        (json!({"v": 1, "i": ID, "t": "words"}).to_string(), 0, "words".to_string()),
        (json!({"v": 2, "i": "another-id", "t": "", "k": "x"}).to_string(), 4, String::new()),
    ] {
        let alice = OlmAccount::new();
        let mut bob = OlmAccount::new();
        let otk = bob.generate_one_time_key().unwrap();
        let account = c(&bob.pickle(PICKLE.to_vec()).unwrap());
        let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
        let first: OlmCiphertext = a.encrypt(plain.clone().into_bytes()).unwrap();
        let ct = c(&vodozemac::base64_encode(&first.body));
        let (mut buf, mut len) = (vec![0u8; 4096], 0);
        let got = unsafe { sis_peek_inbound(PICKLE.as_ptr(), 32, account.as_ptr(), c(&alice.identity_key()).as_ptr(), c(ID).as_ptr(), std::ptr::null(), ct.as_ptr(), 0, buf.as_mut_ptr(), buf.len(), &mut len) };
        assert_eq!((got, String::from_utf8(buf[..len].to_vec()).unwrap()), (code, out.clone()));

        let session = bob.create_inbound_session(alice.identity_key(), first).unwrap().session;
        let pickle = c(&session.pickle(PICKLE.to_vec()).unwrap());
        let second = a.encrypt(plain.into_bytes()).unwrap();
        let ct = c(&vodozemac::base64_encode(&second.body));
        let (mut buf, mut len) = (vec![0u8; 4096], 0);
        let got = unsafe { sis_peek_session(PICKLE.as_ptr(), 32, pickle.as_ptr(), c(ID).as_ptr(), std::ptr::null(), ct.as_ptr(), second.message_type as i32, buf.as_mut_ptr(), buf.len(), &mut len) };
        assert_eq!((got, String::from_utf8(buf[..len].to_vec()).unwrap()), (code, out));
    }
}
