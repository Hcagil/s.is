// rust/src/backup_keys_tests.rs
use crate::api::backup_crypto::*;
use crate::backup_vectors_tests::{binding, pad, unseal, vectors, unhex};

#[test]
fn split_gives_two_halves() {
    let k = backup_make_key().unwrap();
    let h = backup_split_key(k.clone()).unwrap();
    assert_eq!(h.d.len(), 32);
    assert_eq!(h.s.len(), 32);
    // byte-wise XOR of halves equals original key
    let xor: Vec<u8> = h.d.iter().zip(h.s.iter()).map(|(a, b)| a ^ b).collect();
    assert_eq!(xor, k);
    assert_ne!(h.d, k);
    assert_ne!(h.s, k);
    // join halves recovers key
    let joined = backup_join_key(h.d.clone(), h.s.clone()).unwrap();
    assert_eq!(joined, k);
    // joining same half twice does not recover key
    let bad_join = backup_join_key(h.d.clone(), h.d.clone());
    assert!(bad_join.is_ok() && bad_join.unwrap() != k);
    // second split yields different d
    let h2 = backup_split_key(k.clone()).unwrap();
    assert_ne!(h.d, h2.d);
}

#[test]
fn one_half_does_not_open() {
    let k = backup_make_key().unwrap();
    let row = backup_lock_row(k.clone(), binding(), b"abc".to_vec()).unwrap();
    let h = backup_split_key(k.clone()).unwrap();
    // opening with only one half fails
    assert!(backup_open_row(h.d.clone(), binding(), row.clone()).is_err());
    assert!(backup_open_row(h.s.clone(), binding(), row.clone()).is_err());
    // opening with joined halves succeeds
    let joined = backup_join_key(h.d.clone(), h.s.clone()).unwrap();
    assert_eq!(
        backup_open_row(joined, binding(), row.clone()).unwrap(),
        b"abc".to_vec()
    );
}

#[test]
fn two_locks_differ() {
    let k = backup_make_key().unwrap();
    let b1 = binding();
    let b2 = binding();
    let row1 = backup_lock_row(k.clone(), b1, b"content".to_vec()).unwrap();
    let row2 = backup_lock_row(k.clone(), b2, b"content".to_vec()).unwrap();
    // nonces differ
    assert_ne!(&row1[1..25], &row2[1..25]);
    // encrypted parts differ
    assert_ne!(&row1[25..], &row2[25..]);
}

#[test]
fn keys_differ() {
    let k1 = backup_make_key().unwrap();
    let k2 = backup_make_key().unwrap();
    assert_eq!(k1.len(), 32);
    assert_eq!(k2.len(), 32);
    assert_ne!(k1, k2);
    let id1 = backup_key_id(k1.clone()).unwrap();
    let id2 = backup_key_id(k2.clone()).unwrap();
    assert_eq!(id1.len(), 16);
    assert_eq!(id2.len(), 16);
    assert_ne!(id1, id2);
    assert_eq!(backup_key_id(k1.clone()).unwrap(), id1);
    let row = backup_lock_row(k1.clone(), binding(), b"data".to_vec()).unwrap();
    assert!(backup_open_row(k2.clone(), binding(), row).is_err());
}

#[test]
fn reaction_lock_layout() {
    fn reaction() -> BackupRowBinding {
        let mut b = binding();
        b.kind = BackupRowKind::Reaction;
        b.actor = "55555555-5555-4555-8555-555555555555".to_string();
        b
    }
    let k = backup_make_key().unwrap();
    let row = backup_lock_row(k.clone(), reaction(), b"ok".to_vec()).unwrap();
    assert_eq!(row[0], 1);
    assert_eq!(
        unseal(&k, &reaction(), &row),
        Some(pad(b"ok"))
    );
}
