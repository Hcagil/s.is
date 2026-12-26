// rust/src/backup_row_limit_tests.rs
use crate::api::backup_crypto::*;
use crate::backup_vectors_tests::{aad, binding, cipher, unhex, vectors};
use chacha20poly1305::XNonce;
use chacha20poly1305::aead::{Aead, Payload};

/// Helper to create a raw encrypted row with a given padded length.
/// The row format is: [1u8] ++ nonce ++ ciphertext.
/// The ciphertext is produced by encrypting `padded` with the provided key and
/// the AAD derived from `binding()`.
fn raw_row(k: &[u8], padded_len: usize) -> Vec<u8> {
    let mut padded = vec![0u8; padded_len];
    padded[0..4].copy_from_slice(&(3u32).to_be_bytes());
    padded[4..7].copy_from_slice(b"abc");
    let nonce = [9u8; 24];
    let n = XNonce::try_from(&nonce[..]).unwrap();
    let ct = cipher(k).encrypt(&n, Payload {
        msg: &padded,
        aad: &aad(&binding()),
    }).unwrap();
    let mut row = vec![1u8];
    row.extend_from_slice(&nonce);
    row.extend_from_slice(&ct);
    row
}

#[test]
fn rows_over_the_limit_are_refused() {
    let k = unhex(vectors()["k_hex"].as_str().unwrap());

    // Case 1: 51200 bytes padded row (51241 bytes total)
    let row = raw_row(&k, 51200);
    assert_eq!(row.len(), 51241);
    assert_eq!(
        backup_open_row(k.clone(), binding(), row).unwrap(),
        b"abc".to_vec()
    );

    // Case 2: 51201 bytes padded row (51242 bytes total) should be refused
    let row = raw_row(&k, 51201);
    assert_eq!(row.len(), 51242);
    assert!(backup_open_row(k.clone(), binding(), row).is_err(), "51242 bytes must be refused");

    // Case 3: 52224 bytes padded row (52265 bytes total) should be refused
    let row = raw_row(&k, 52224);
    assert_eq!(row.len(), 52265);
    assert!(backup_open_row(k.clone(), binding(), row).is_err(), "52265 bytes must be refused");
}
