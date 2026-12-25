use crate::api::backup_crypto::*;
use crate::backup_vectors_tests::{binding, unhex, vectors, unseal, pad, seal};

fn k() -> Vec<u8> {
    unhex(vectors()["k_hex"].as_str().unwrap())
}
fn row() -> Vec<u8> {
    unhex(vectors()["row"]["row_hex"].as_str().unwrap())
}
fn with<F>(f: F) -> BackupRowBinding
where
    F: FnOnce(&mut BackupRowBinding),
{
    let mut b = binding();
    f(&mut b);
    b
}

const A: &str = "55555555-5555-4555-8555-555555555555";
const B: &str = "66666666-6666-4666-8666-666666666666";

#[test]
fn unchanged_row_opens() {
    assert!(backup_open_row(k(), binding(), row()).is_ok());
}

#[test]
fn each_message_field_alone() {
    let tests = vec![
        ("owner", with(|b| b.owner = B.into())),
        ("chat", with(|b| b.chat = B.into())),
        ("message", with(|b| b.message = B.into())),
        ("sender", with(|b| b.sender = B.into())),
        ("version 8", with(|b| b.version = 8)),
        ("version 7-1", with(|b| b.version = 7 - 1)),
        ("hash[0]^=1", with(|b| {
            b.hash[0] ^= 1;
        })),
        ("hash[31]^=1", with(|b| {
            b.hash[31] ^= 1;
        })),
    ];
    for (name, b) in tests {
        assert!(
            backup_open_row(k(), b, row()).is_err(),
            "field {} should fail",
            name
        );
    }
}

#[test]
fn reaction_actor_alone() {
    fn base() -> BackupRowBinding {
        with(|b| {
            b.kind = BackupRowKind::Reaction;
            b.actor = A.into();
        })
    }

    let row = seal(&k(), &base(), b"x", &[7u8; 24]);

    assert!(backup_open_row(k(), base(), row.clone()).is_ok());

    let mut x = base();
    x.actor = B.into();
    assert!(backup_open_row(k(), x, row.clone()).is_err(), "actor");

    let mut x = base();
    x.owner = B.into();
    assert!(backup_open_row(k(), x, row.clone()).is_err(), "owner");

    let mut x = base();
    x.chat = B.into();
    assert!(backup_open_row(k(), x, row.clone()).is_err(), "chat");

    let mut x = base();
    x.message = B.into();
    assert!(backup_open_row(k(), x, row.clone()).is_err(), "message");

    let mut x = base();
    x.sender = B.into();
    assert!(backup_open_row(k(), x, row.clone()).is_err(), "sender");
}

#[test]
fn every_byte_flipped() {
    for i in 0..row().len() {
        let mut r = row();
        r[i] ^= 1;
        assert!(
            backup_open_row(k(), binding(), r).is_err(),
            "byte {} should fail",
            i
        );
    }
}

#[test]
fn format_byte() {
    for &val in &[0u8, 2u8, 255u8] {
        let mut r = row();
        r[0] = val;
        assert!(
            backup_open_row(k(), binding(), r).is_err(),
            "format byte {} should fail",
            val
        );
    }
}

#[test]
fn cut_and_longer() {
    let lens = [0usize, 1, 2, 24, 25, 26, 40, 41, row().len() - 1];
    for &n in &lens {
        let mut r = row();
        let sub = r[..n].to_vec();
        assert!(
            backup_open_row(k(), binding(), sub).is_err(),
            "cut length {} should fail",
            n
        );
    }
    // one extra byte
    let mut r = row();
    r.push(0);
    assert!(backup_open_row(k(), binding(), r).is_err());
    // first byte removed
    let mut r = row();
    r.drain(..1);
    assert!(backup_open_row(k(), binding(), r).is_err());
    // twice concatenated
    let mut r = row();
    r.extend_from_slice(&row());
    assert!(backup_open_row(k(), binding(), r).is_err());
    // 5000 bytes of 1
    let r = vec![1u8; 5000];
    assert!(backup_open_row(k(), binding(), r).is_err());
}

#[test]
fn one_plain_error() {
    let mut errors = Vec::new();

    // wrong key
    errors.push(
        backup_open_row(vec![9u8; 32], binding(), row())
            .unwrap_err(),
    );
    // flipped last byte
    let mut r = row();
    *r.last_mut().unwrap() ^= 1;
    errors.push(backup_open_row(k(), binding(), r).unwrap_err());
    // empty row
    errors.push(backup_open_row(k(), binding(), Vec::new()).unwrap_err());
    // row of 10 bytes
    errors.push(backup_open_row(k(), binding(), vec![0u8; 10]).unwrap_err());
    // format byte 2
    let mut r = row();
    r[0] = 2;
    errors.push(backup_open_row(k(), binding(), r).unwrap_err());
    // changed owner
    let mut b = binding();
    b.owner = B.into();
    errors.push(backup_open_row(k(), b, row()).unwrap_err());

    let first = &errors[0];
    for e in &errors[1..] {
        assert_eq!(e, first, "error messages should be identical");
    }
    assert!(
        !first.contains("Merhaba"),
        "error should not contain content string"
    );
}
