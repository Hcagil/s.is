use crate::api::megolm::*;

const KEY: [u8; 32] = [7; 32];

fn say(out: &mut GroupOutbound, s: &str) -> Vec<u8> {
    out.encrypt(s.as_bytes().to_vec())
}

fn hear(i: &mut GroupInbound, m: &[u8]) -> Option<(String, u32)> {
    i.decrypt(m.to_vec()).ok().map(|p| (String::from_utf8(p.plaintext).unwrap(), p.index))
}

#[test]
fn a_late_member_reads_from_their_index_and_nothing_before() {
    let mut out = GroupOutbound::new();
    let mut own = out.inbound();
    let sent: Vec<_> = (0..5).map(|n| say(&mut out, &format!("m{n}"))).collect();
    let mut late = GroupInbound::import(own.export_at(3).unwrap()).unwrap();
    assert_eq!(late.session_id(), out.session_id());
    assert_eq!(late.first_index(), 3);
    for n in 0..5 {
        assert_eq!(hear(&mut own, &sent[n]), Some((format!("m{n}"), n as u32)));
        assert_eq!(hear(&mut late, &sent[n]).is_some(), n >= 3);
        assert_eq!(group_message_index(sent[n].clone()).unwrap(), n as u32);
    }
    assert!(late.export_at(2).is_none(), "nobody can hand back what they never had");
}

#[test]
fn another_session_or_a_changed_message_does_not_open() {
    let (mut a, mut b) = (GroupOutbound::new(), GroupOutbound::new());
    let mut of_a = a.inbound();
    let forged = say(&mut b, "hi");
    assert!(hear(&mut of_a, &forged).is_none());
    let sent = say(&mut a, "hi");
    for i in 0..sent.len() {
        let mut bad = sent.clone();
        bad[i] ^= 1;
        assert!(hear(&mut of_a, &bad).is_none(), "byte {i}");
    }
    assert!(hear(&mut of_a, &sent).is_some());
    assert!(group_message_index(vec![1, 2, 3]).is_err());
}

#[test]
fn a_restart_keeps_both_sides_and_a_wrong_key_opens_nothing() {
    let mut out = GroupOutbound::new();
    let mut inb = out.inbound();
    say(&mut out, "one");
    let (po, pi) = (out.pickle(KEY.to_vec()).unwrap(), inb.pickle(KEY.to_vec()).unwrap());
    assert!(GroupOutbound::from_pickle(po.clone(), vec![8; 32]).is_err());
    assert!(GroupInbound::from_pickle(pi.clone(), vec![8; 32]).is_err());
    assert!(out.pickle(vec![1; 5]).is_err());
    let mut out = GroupOutbound::from_pickle(po, KEY.to_vec()).unwrap();
    inb = GroupInbound::from_pickle(pi, KEY.to_vec()).unwrap();
    assert_eq!(out.index(), 1);
    let two = say(&mut out, "two");
    assert_eq!(hear(&mut inb, &two), Some(("two".into(), 1)));
}

#[test]
fn merging_keeps_the_longer_reach_and_refuses_a_stranger() {
    let mut out = GroupOutbound::new();
    let mut full = out.inbound();
    say(&mut out, "a");
    say(&mut out, "b");
    let late = GroupInbound::import(full.export_at(2).unwrap()).unwrap();
    assert_eq!(late.merged(&full).unwrap().first_index(), 0);
    assert_eq!(full.merged(&late).unwrap().first_index(), 0);
    assert!(full.merged(&GroupOutbound::new().inbound()).is_none());
    // Same session id, another ratchet: a made-up key must not replace a good one.
    let mut raw = base64_of(&full.export_at(2).unwrap());
    raw[10] ^= 1;
    if let Ok(fake) = GroupInbound::import(b64(&raw)) {
        assert!(full.merged(&fake).is_none());
    }
}

fn base64_of(s: &str) -> Vec<u8> {
    vodozemac::base64_decode(s).unwrap()
}
fn b64(b: &[u8]) -> String {
    vodozemac::base64_encode(b)
}
