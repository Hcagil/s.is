use crate::admin_file_crypto_tests::{key, open, plaintext, seal};
use std::io::Cursor;
use crate::api::admin_file_crypto::*;

#[test]
fn flipped_last_bit() {
    let n = 5;
    let mut ct = seal(n, 1);
    assert!(open(seal(n, 1), 1).is_ok());
    let l = ct.len() - 1;
    ct[l] ^= 1;
    assert!(open(ct, 1).is_err());
}

#[test]
fn flipped_body_byte() {
    let n = 100;
    let mut ct = seal(n, 1);
    assert!(open(seal(n, 1), 1).is_ok());
    ct[3] ^= 1;
    assert!(open(ct, 1).is_err());
}

#[test]
fn truncated_at_chunk_boundary() {
    // Case 1: 65537 bytes -> 2 chunks, truncate to first chunk
    let n1 = 65537;
    let mut ct1 = seal(n1, 1);
    assert!(open(seal(n1, 1), 1).is_ok());
    ct1.truncate(65552);
    assert!(open(ct1, 1).is_err());

    // Case 2: 131072 bytes -> 2 chunks, truncate to first chunk
    let n2 = 131072;
    let mut ct2 = seal(n2, 1);
    assert!(open(seal(n2, 1), 1).is_ok());
    ct2.truncate(65552);
    assert!(open(ct2, 1).is_err());
}

#[test]
fn appended_chunk() {
    // n = 65537 + 65552 zero bytes appended
    let mut ct = seal(65537, 1);
    assert!(open(seal(65537, 1), 1).is_ok());
    ct.extend(vec![0u8; 65552]);
    assert!(open(ct, 1).is_err());

    // n = 5 with 16 zero bytes appended
    let mut ct2 = seal(5, 1);
    assert!(open(seal(5, 1), 1).is_ok());
    ct2.extend(vec![0u8; 16]);
    assert!(open(ct2, 1).is_err());

    // n = 65536 with 16 zero bytes appended (empty extra chunk)
    let mut ct3 = seal(65536, 1);
    assert!(open(seal(65536, 1), 1).is_ok());
    ct3.extend(vec![0u8; 16]);
    assert!(open(ct3, 1).is_err());
}

#[test]
fn swapped_chunks() {
    let n = 131073; // 3 chunks
    let ct = seal(n, 1);
    assert!(open(seal(n, 1), 1).is_ok());
    let c = 65552;
    let swapped = [&ct[c..2 * c], &ct[0..c], &ct[2 * c..]].concat();
    assert!(open(swapped, 1).is_err());
}

#[test]
fn dropped_first_chunk() {
    let n = 131073; // 3 chunks
    let ct = seal(n, 1);
    assert!(open(seal(n, 1), 1).is_ok());
    let dropped = ct[65552..].to_vec();
    assert!(open(dropped, 1).is_err());
}

#[test]
fn empty_and_short_inputs() {
    assert!(open(vec![], 1).is_err());
    assert!(open(vec![0u8; 15], 1).is_err());
    assert!(open(vec![0u8; 16], 1).is_err());
}

#[test]
fn last_chunk_flag_matters() {
    // n = 65536 opens OK
    let ct_full = seal(65536, 1);
    assert!(open(ct_full, 1).is_ok());

    // first chunk of 131072 (2 chunks) alone should error
    let ct_two_chunks = seal(131072, 1);
    let first_chunk = ct_two_chunks[..65552].to_vec();
    assert!(open(first_chunk, 1).is_err());
}
