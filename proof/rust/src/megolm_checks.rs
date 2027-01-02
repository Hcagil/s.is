//! rust/src/api/megolm.rs, checked over every case of a bounded set: one
//! session of N messages, every export index, every message, every merge,
//! every changed byte of a message, and a second session beside it.
use crate::api::megolm::*;

const N: u32 = 6;

fn session(n: u32) -> (GroupOutbound, Vec<Vec<u8>>) {
    let mut out = GroupOutbound::new();
    let msgs = (0..n).map(|i| out.encrypt(format!("message {i}").into_bytes())).collect();
    (out, msgs)
}

#[test]
fn a_key_from_index_e_opens_exactly_the_messages_from_e_on() {
    let (out, msgs) = session(N);
    let mut all = {
        // made before the first message: reads them all
        let fresh = GroupOutbound::new();
        assert_eq!(fresh.inbound().first_index(), 0);
        fresh
    };
    let _ = &mut all;
    let mut start = GroupOutbound::from_pickle(out.pickle(vec![1; 32]).unwrap(), vec![1; 32]).unwrap();
    assert_eq!(start.session_id(), out.session_id());
    assert_eq!(start.index(), N);
    // the sender's own inbound copy is made at the next index
    assert_eq!(start.inbound().first_index(), N);
    let _ = start.encrypt(b"x".to_vec());
    // an inbound reading everything: import of an export at 0 from a reader made before message 0
    let (out0, msgs0) = {
        let mut o = GroupOutbound::new();
        let reader = o.inbound();
        let m: Vec<Vec<u8>> = (0..N).map(|i| o.encrypt(format!("m{i}").into_bytes())).collect();
        (reader, m)
    };
    let mut full = out0;
    for e in 0..=N {
        let key = full.export_at(e).expect("a reader from 0 exports every later index");
        let mut r = GroupInbound::import(key).unwrap();
        assert_eq!(r.first_index(), e);
        assert_eq!(r.session_id(), full.session_id());
        for (j, m) in msgs0.iter().enumerate() {
            let j = j as u32;
            assert_eq!(group_message_index(m.clone()).unwrap(), j);
            let opened = r.decrypt(m.clone());
            assert_eq!(opened.is_ok(), j >= e, "export {e} message {j}");
            if let Ok(p) = opened {
                assert_eq!(p.index, j);
                assert_eq!(p.plaintext, format!("m{j}").into_bytes());
            }
        }
        // a key never reaches back before its own start
        for back in 0..e {
            assert!(r.export_at(back).is_none(), "export {e} gave {back}");
        }
        // opens as often as asked
        if e < N {
            let m = msgs0[e as usize].clone();
            assert!(r.decrypt(m.clone()).is_ok() && r.decrypt(m).is_ok());
        }
    }
    // messages of one session never open under another
    let mut other = GroupInbound::import(full.export_at(0).unwrap()).unwrap();
    for m in &msgs {
        assert!(other.decrypt(m.clone()).is_err());
    }
}

#[test]
fn a_merge_keeps_the_one_that_reads_further_back_and_never_mixes_sessions() {
    let mut o = GroupOutbound::new();
    let mut reader = o.inbound();
    let msgs: Vec<Vec<u8>> = (0..N).map(|i| o.encrypt(vec![i as u8])).collect();
    for a in 0..N {
        for b in 0..N {
            let ka = GroupInbound::import(reader.export_at(a).unwrap()).unwrap();
            let kb = GroupInbound::import(reader.export_at(b).unwrap()).unwrap();
            let mut m = ka.merged(&kb).expect("same session");
            assert_eq!(m.first_index(), a.min(b));
            for (j, msg) in msgs.iter().enumerate() {
                assert_eq!(m.decrypt(msg.clone()).is_ok(), j as u32 >= a.min(b));
            }
        }
    }
    let stranger = GroupOutbound::new().inbound();
    assert!(reader.merged(&stranger).is_none());
}

/// A changed byte that still opens (some do: the run prints which) must
/// give the same text at the same index as the message itself.
#[test]
fn every_changed_byte_of_a_message_is_refused_or_says_the_same() {
    let mut o = GroupOutbound::new();
    let mut reader = o.inbound();
    for idx in 0..3u32 {
        let msg = o.encrypt(b"hello group".to_vec());
        assert!(reader.decrypt(msg.clone()).is_ok());
        let mut still = vec![];
        for at in 0..msg.len() {
            for bit in 0..8 {
                let mut x = msg.clone();
                x[at] ^= 1 << bit;
                if let Ok(p) = reader.decrypt(x.clone()) {
                    assert_eq!(p.plaintext, b"hello group", "byte {at} bit {bit}");
                    assert_eq!(p.index, idx, "byte {at} bit {bit}");
                    assert_eq!(group_message_index(x).unwrap(), idx, "byte {at} bit {bit}");
                    still.push((at, bit));
                }
            }
        }
        println!("megolm index {idx}: {} of {} one-bit changes still open, each as the same text and index: {still:?}", still.len(), msg.len() * 8);
        for cut in 0..msg.len() {
            assert!(reader.decrypt(msg[..cut].to_vec()).is_err());
        }
    }
}

#[test]
fn bad_keys_and_pickles_are_refused() {
    assert!(GroupInbound::import("not a key".into()).is_err());
    let o = GroupOutbound::new();
    let p = o.pickle(vec![3; 32]).unwrap();
    assert!(GroupOutbound::from_pickle(p.clone(), vec![4; 32]).is_err());
    assert!(GroupOutbound::from_pickle(p, vec![3; 31]).is_err());
    assert!(o.pickle(vec![0; 16]).is_err());
    let i = o.inbound();
    let q = i.pickle(vec![3; 32]).unwrap();
    assert!(GroupInbound::from_pickle(q.clone(), vec![5; 32]).is_err());
    assert_eq!(GroupInbound::from_pickle(q, vec![3; 32]).unwrap().session_id(), o.session_id());
    assert!(group_message_index(vec![1, 2, 3]).is_err());
}
