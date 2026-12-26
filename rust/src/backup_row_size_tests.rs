// rust/src/backup_row_size_tests.rs
use crate::api::backup_crypto::*;
use crate::backup_vectors_tests::{binding, unhex, vectors, unseal, pad};

fn bad(i: usize) -> BackupRowBinding {
    let mut b = binding();
    match i {
        0 => b.owner = "nope".to_string(),
        1 => b.chat = "".to_string(),
        2 => b.message = "1234".to_string(),
        3 => b.sender = "zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz".to_string(),
        4 => b.actor = "x".to_string(),
        5 => b.hash.truncate(31),
        6 => b.hash.push(0),
        7 => {
            b.kind = BackupRowKind::Message;
            b.actor = "55555555-5555-4555-8555-555555555555".to_string();
        }
        8 => {
            b.kind = BackupRowKind::Reaction;
            b.actor = "00000000-0000-0000-0000-000000000000".to_string();
        }
        _ => {}
    }
    b
}

#[test]
fn sizes() {
    let k_hex = vectors()["k_hex"].as_str().unwrap().to_owned();
    let k = unhex(&k_hex);
    let cases = [
        (0usize, 297usize),
        (1, 297),
        (252, 297),
        (253, 553),
        (508, 553),
        (509, 1065),
        (1020, 1065),
        (1021, 2089),
        (51196, 51241),
    ];
    for (n, row_len) in &cases {
        let content: Vec<u8> = (0..*n).map(|i| (i % 251) as u8).collect();
        let row = backup_lock_row(k.clone(), binding(), content.clone()).unwrap();
        assert_eq!(row.len(), *row_len);
        assert!(row.len() >= 40 && row.len() <= 52000);
        assert_eq!(unseal(&k, &binding(), &row), Some(pad(&content)));
        let opened = backup_open_row(k.clone(), binding(), row).unwrap();
        assert_eq!(opened, content);
    }
}

#[test]
fn too_large_content_refused() {
    let k_hex = vectors()["k_hex"].as_str().unwrap().to_owned();
    let k = unhex(&k_hex);
    let too_large = vec![0u8; 51197];
    assert!(backup_lock_row(k.clone(), binding(), too_large).is_err());
    let too_large = vec![0u8; 60000];
    assert!(backup_lock_row(k.clone(), binding(), too_large).is_err());
}

#[test]
fn wrong_key_length() {
    let valid_k = unhex(vectors()["k_hex"].as_str().unwrap());
    let valid_row = backup_lock_row(valid_k.clone(), binding(), vec![1u8; 10]).unwrap();
    for len in [0usize, 31, 33] {
        let k = vec![1u8; len];
        assert!(backup_lock_row(k.clone(), binding(), vec![1u8; 10]).is_err());
        assert!(backup_open_row(k.clone(), binding(), valid_row.clone()).is_err());
        assert!(backup_key_id(k.clone()).is_err());
        assert!(backup_split_key(k.clone()).is_err());
        assert!(backup_join_key(k.clone(), vec![1u8; 32]).is_err());
        assert!(backup_join_key(vec![1u8; 32], k.clone()).is_err());
    }
}

#[test]
fn bad_binding_refused() {
    let k = unhex(vectors()["k_hex"].as_str().unwrap());
    let row = backup_lock_row(k.clone(), binding(), vec![1u8; 10]).unwrap();
    for i in 0..9 {
        assert!(
            backup_lock_row(k.clone(), bad(i), vec![1u8; 10]).is_err(),
            "lock {}",
            i
        );
        assert!(
            backup_open_row(k.clone(), bad(i), row.clone()).is_err(),
            "open {}",
            i
        );
    }
}
