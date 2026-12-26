//! rust/src/api/olm.rs, checked over a bounded set: a session both ways,
//! every changed byte of a signature check, a message replayed, a message of
//! the wrong type, and pickles under the wrong key.
use crate::api::olm::*;

fn pair() -> (OlmAccount, OlmAccount, OlmSession, OlmSession) {
    let alice = OlmAccount::new();
    let mut bob = OlmAccount::new();
    let otk = bob.generate_one_time_key().unwrap();
    let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
    let first = a.encrypt(b"first".to_vec()).unwrap();
    assert_eq!(first.message_type, 0);
    let inbound = bob.create_inbound_session(alice.identity_key(), first).unwrap();
    assert_eq!(inbound.plaintext, b"first");
    (alice, bob, a, inbound.session)
}

#[test]
fn a_signature_opens_only_for_its_key_and_text() {
    let a = OlmAccount::new();
    let text = "sis-group-v1|u|c|s".to_string();
    let sig = a.sign(text.clone());
    assert!(olm_verify(a.ed25519_key(), text.clone(), sig.clone()).is_ok());
    assert!(olm_verify(OlmAccount::new().ed25519_key(), text.clone(), sig.clone()).is_err());
    for i in 0..text.len() {
        let mut t = text.clone().into_bytes();
        t[i] ^= 1;
        assert!(olm_verify(a.ed25519_key(), String::from_utf8(t).unwrap(), sig.clone()).is_err());
    }
    let s = sig.as_bytes();
    for i in 0..s.len() {
        for c in [b'A', b'B', b'+', b'/'] {
            if s[i] == c {
                continue;
            }
            let mut t = s.to_vec();
            t[i] = c;
            let changed = String::from_utf8(t).unwrap();
            // the last character of base64 carries padding bits
            if olm_verify(a.ed25519_key(), text.clone(), changed).is_ok() {
                assert_eq!(i, s.len() - 1, "byte {i}");
            }
        }
    }
}

#[test]
fn messages_open_once_on_the_right_side_only() {
    let (_alice, _bob, mut a, mut b) = pair();
    for round in 0..4 {
        let m = a.encrypt(format!("a{round}").into_bytes()).unwrap();
        let copy = OlmCiphertext { message_type: m.message_type, body: m.body.clone() };
        assert_eq!(b.decrypt(m).unwrap(), format!("a{round}").into_bytes());
        // the same message again does not open a second time
        assert!(b.decrypt(copy).is_err());
        let r = b.encrypt(format!("b{round}").into_bytes()).unwrap();
        let back = OlmCiphertext { message_type: r.message_type, body: r.body.clone() };
        // a message is not opened by the session that wrote it
        assert!(b.decrypt(back).is_err());
        assert_eq!(a.decrypt(r).unwrap(), format!("b{round}").into_bytes());
    }
}

#[test]
fn a_pre_key_message_opens_only_with_the_senders_identity_key() {
    let alice = OlmAccount::new();
    let mut bob = OlmAccount::new();
    let otk = bob.generate_one_time_key().unwrap();
    let mut a = alice.create_outbound_session(bob.identity_key(), otk).unwrap();
    let m = a.encrypt(b"hi".to_vec()).unwrap();
    let copy = || OlmCiphertext { message_type: m.message_type, body: m.body.clone() };
    assert!(bob.create_inbound_session(OlmAccount::new().identity_key(), copy()).is_err());
    assert!(bob.create_inbound_session(alice.identity_key(), OlmCiphertext { message_type: 1, body: m.body.clone() }).is_err());
    assert_eq!(olm_pre_key_session_id(copy()).unwrap(), a.session_id());
    assert!(bob.create_inbound_session(alice.identity_key(), copy()).is_ok());
    // the one-time key is used up
    assert!(bob.create_inbound_session(alice.identity_key(), copy()).is_err());
}

#[test]
fn pickles_need_their_key() {
    let (alice, _bob, a, _b) = pair();
    let p = alice.pickle(vec![9; 32]).unwrap();
    assert!(OlmAccount::from_pickle(p.clone(), vec![8; 32]).is_err());
    assert!(OlmAccount::from_pickle(p.clone(), vec![9; 31]).is_err());
    assert_eq!(OlmAccount::from_pickle(p, vec![9; 32]).unwrap().identity_key(), alice.identity_key());
    let s = a.pickle(vec![9; 32]).unwrap();
    assert!(OlmSession::from_pickle(s.clone(), vec![1; 32]).is_err());
    assert_eq!(OlmSession::from_pickle(s, vec![9; 32]).unwrap().session_id(), a.session_id());
    assert!(alice.pickle(vec![0; 3]).is_err());
}
