// rust/src/admin_view_note_tests.rs
use crate::api::admin_view_crypto::*;

const PHONE_SECRET: [u8; 32] = [
    0xa8, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x41,
];
const COMPUTER_SECRET: [u8; 32] = [
    0xb0, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02,
    0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02,
    0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02,
    0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x42,
];
const EPH_SECRET: [u8; 32] = [
    0xc8, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03,
    0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03,
    0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03,
    0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x03, 0x43,
];
const PHONE_PUBLIC: [u8; 32] = [
    0x57, 0x75, 0xdb, 0xf4, 0xab, 0x8e, 0x43, 0xab,
    0xc3, 0xee, 0x04, 0x82, 0xab, 0x49, 0x00, 0x37,
    0xf0, 0x41, 0x55, 0x0f, 0x16, 0x91, 0x17, 0xfc,
    0xad, 0xd0, 0x5f, 0xb8, 0x7a, 0xfc, 0x99, 0x3c,
];
const COMPUTER_PUBLIC: [u8; 32] = [
    0x67, 0x32, 0x75, 0x96, 0x46, 0xba, 0x9a, 0x0d,
    0x21, 0x62, 0xa0, 0xcc, 0xb7, 0x34, 0xdb, 0x91,
    0xff, 0x00, 0xb3, 0xcb, 0x35, 0x78, 0x14, 0x18,
    0x76, 0x5b, 0xdd, 0x13, 0xeb, 0x2d, 0xbb, 0x0b,
];
const E_PUB: [u8; 32] = [
    0x49, 0xa8, 0x4f, 0xd3, 0xd8, 0x09, 0x11, 0x6e,
    0xf4, 0x1c, 0x70, 0x11, 0xeb, 0xac, 0x15, 0xa4,
    0x9a, 0x1a, 0x40, 0x55, 0xaa, 0xe1, 0x37, 0xb0,
    0xe1, 0xb8, 0xd1, 0xae, 0x44, 0x26, 0x73, 0x05,
];
const PLAINTEXT: &[u8] = br#"{"t":"talk","text":"hello admin view"}"#;

#[test]
fn note_roundtrip() {
    let comp = admin_view_generate_keypair().expect("gen comp");
    let phone = admin_view_generate_keypair().expect("gen phone");
    let wire = admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        2,
        1,
        5,
        vec![7u8; 100],
    )
    .expect("seal");
    assert_eq!(wire.len(), 1073);
    let plain = admin_view_open(
        phone.secret.clone(),
        comp.public.clone(),
        2,
        1,
        5,
        wire,
    )
    .expect("open");
    assert_eq!(plain, vec![7u8; 100]);
}

#[test]
fn note_wire_is_always_1073() {
    let comp = admin_view_generate_keypair().expect("gen comp");
    let phone = admin_view_generate_keypair().expect("gen phone");
    for len in &[0usize, 1, 500, 1020] {
        let plain = vec![0u8; *len];
        let wire = admin_view_seal(
            comp.secret.clone(),
            phone.public.clone(),
            2,
            1,
            5,
            plain,
        )
        .expect("seal");
        assert_eq!(wire.len(), 1073);
    }
}

#[test]
fn note_plaintext_limit() {
    let comp = admin_view_generate_keypair().expect("gen comp");
    let phone = admin_view_generate_keypair().expect("gen phone");
    let ok_plain = vec![0u8; 1020];
    let wire_ok = admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        2,
        1,
        5,
        ok_plain.clone(),
    )
    .expect("seal ok");
    assert_eq!(wire_ok.len(), 1073);
    let bad_plain = vec![0u8; 1021];
    assert!(admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        2,
        1,
        5,
        bad_plain
    )
    .is_err());
    // control: down direction accepts 1021
    let wire_down = admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        0,
        1,
        5,
        vec![0u8; 1021],
    )
    .expect("seal down");
    assert_eq!(wire_down.len(), 49 + 2048);
}

#[test]
fn note_not_down_not_up() {
    let comp = admin_view_generate_keypair().expect("gen comp");
    let phone = admin_view_generate_keypair().expect("gen phone");
    let wire_note = admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        2,
        1,
        5,
        vec![0u8; 100],
    )
    .expect("seal note");
    assert!(admin_view_open(
        phone.secret.clone(),
        comp.public.clone(),
        0,
        1,
        5,
        wire_note.clone()
    )
    .is_err());
    assert!(admin_view_open(
        phone.secret.clone(),
        comp.public.clone(),
        1,
        1,
        5,
        wire_note.clone()
    )
    .is_err());
    let wire_down = admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        0,
        1,
        5,
        vec![0u8; 100],
    )
    .expect("seal down");
    assert!(admin_view_open(
        phone.secret.clone(),
        comp.public.clone(),
        2,
        1,
        5,
        wire_down.clone()
    )
    .is_err());
    let wire_up = admin_view_seal(
        phone.secret.clone(),
        comp.public.clone(),
        1,
        1,
        5,
        vec![0u8; 100],
    )
    .expect("seal up");
    assert!(admin_view_open(
        comp.secret.clone(),
        phone.public.clone(),
        2,
        1,
        5,
        wire_up.clone()
    )
    .is_err());
}

#[test]
fn note_vector_wire_matches_the_python_wire_hash() {
    use sha2::{Digest, Sha256};
    // Same inputs as the computer side's admin_note_vector.json (dir note, epoch 1, n 7).
    let plain = br#"{"t":"talk","text":"hello admin view"}"#;
    let wire = admin_view_seal_with_ephemeral(COMPUTER_SECRET, PHONE_PUBLIC, EPH_SECRET, 2, 1, 7, plain).expect("seal");
    assert_eq!(wire.len(), 1073);
    let hex: String = Sha256::digest(&wire).iter().map(|b| format!("{:02x}", b)).collect();
    assert_eq!(hex, "c0849c1b0b8581d620fcca94bf2951bd7939fcf028471a407d8550f377d3756b");
    let opened = admin_view_open(PHONE_SECRET.to_vec(), COMPUTER_PUBLIC.to_vec(), 2, 1, 7, wire).expect("open");
    assert_eq!(opened, plain.to_vec());
}

#[test]
fn note_vector() {
    let wire = admin_view_seal_with_ephemeral(
        COMPUTER_SECRET,
        PHONE_PUBLIC,
        EPH_SECRET,
        2,
        1,
        7,
        PLAINTEXT,
    )
    .expect("seal");
    assert_eq!(wire.len(), 1073);
    assert_eq!(wire[0], 0x01);
    assert_eq!(&wire[1..33], &E_PUB);
    let plain = admin_view_open(
        PHONE_SECRET.to_vec(),
        COMPUTER_PUBLIC.to_vec(),
        2,
        1,
        7,
        wire.clone(),
    )
    .expect("open");
    assert_eq!(plain, PLAINTEXT);
    let wire_down = admin_view_seal_with_ephemeral(
        COMPUTER_SECRET,
        PHONE_PUBLIC,
        EPH_SECRET,
        0,
        1,
        7,
        PLAINTEXT,
    )
    .expect("seal down");
    assert_ne!(wire, wire_down);
}

#[test]
fn note_refuses_wrong_context() {
    let wire = admin_view_seal_with_ephemeral(
        COMPUTER_SECRET,
        PHONE_PUBLIC,
        EPH_SECRET,
        2,
        1,
        7,
        PLAINTEXT,
    )
    .expect("seal");
    assert!(admin_view_open(
        PHONE_SECRET.to_vec(),
        COMPUTER_PUBLIC.to_vec(),
        2,
        2,
        7,
        wire.clone()
    )
    .is_err());
    assert!(admin_view_open(
        PHONE_SECRET.to_vec(),
        COMPUTER_PUBLIC.to_vec(),
        2,
        1,
        8,
        wire.clone()
    )
    .is_err());
    assert!(admin_view_open(
        COMPUTER_SECRET.to_vec(),
        PHONE_PUBLIC.to_vec(),
        2,
        1,
        7,
        wire.clone()
    )
    .is_err());
    let mut bad = wire.clone();
    bad[100] ^= 0x01;
    assert!(admin_view_open(
        PHONE_SECRET.to_vec(),
        COMPUTER_PUBLIC.to_vec(),
        2,
        1,
        7,
        bad
    )
    .is_err());
    // correct open
    let _ = admin_view_open(
        PHONE_SECRET.to_vec(),
        COMPUTER_PUBLIC.to_vec(),
        2,
        1,
        7,
        wire.clone(),
    )
    .expect("ok");
}

#[test]
fn note_refuses_dir_3() {
    let comp = admin_view_generate_keypair().expect("gen comp");
    let phone = admin_view_generate_keypair().expect("gen phone");
    assert!(admin_view_seal(
        comp.secret.clone(),
        phone.public.clone(),
        3,
        1,
        5,
        vec![0u8; 10],
    )
    .is_err());
}
