use crate::api::admin_file_crypto::*;
use std::io::Cursor;
use serde_json::Value;

pub(crate) fn hex_decode(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()
}
pub(crate) fn plaintext(n: usize) -> Vec<u8> {
    (0..n).map(|i| ((i * 7 + 3) % 256) as u8).collect()
}
pub(crate) fn key() -> Vec<u8> { (0..32u8).collect() }
pub(crate) fn seal(n: usize, dir: u8) -> Vec<u8> {
    let mut out = Vec::new();
    encrypt_stream(&mut Cursor::new(plaintext(n)), &mut out, &key(), dir).unwrap();
    out
}
pub(crate) fn open(ct: Vec<u8>, dir: u8) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    decrypt_stream(&mut Cursor::new(ct), &mut out, &key(), dir)?;
    Ok(out)
}
pub(crate) fn vector() -> Value {
    serde_json::from_str(include_str!("../testdata/admin_files_vector.json")).unwrap()
}
pub(crate) fn dir_of(c: &Value) -> u8 {
    if c["dir"].as_str().unwrap() == "up" { 1 } else { 2 }
}

#[test]
fn vector_key_is_bytes_0_to_31() {
    assert_eq!(hex_decode(vector()["key_hex"].as_str().unwrap()), key());
}

#[test]
fn vector_encrypt_matches_all_cases() {
    for c in vector()["cases"].as_array().unwrap() {
        let n = c["n"].as_u64().unwrap() as usize;
        let mut out = Vec::new();
        let sealed = encrypt_stream(&mut Cursor::new(plaintext(n)), &mut out, &key(), dir_of(c)).unwrap();
        assert_eq!(sealed.csize, c["csize"].as_u64().unwrap());
        assert_eq!(sealed.digest, c["digest"].as_str().unwrap());
        assert_eq!(out.len() as u64, sealed.csize);
        if let Some(ct_hex) = c.get("ct_hex").and_then(|v| v.as_str()) {
            assert_eq!(out, hex_decode(ct_hex));
        }
    }
}

#[test]
fn vector_decrypt_all_cases() {
    for c in vector()["cases"].as_array().unwrap() {
        let n = c["n"].as_u64().unwrap() as usize;
        let ct = seal(n, dir_of(c));
        assert_eq!(open(ct, dir_of(c)).unwrap(), plaintext(n));
    }
}

#[test]
fn sizes() {
    assert_eq!(seal(0, 1).len(), 16);
    assert_eq!(seal(65536, 1).len(), 65552);
    assert_eq!(seal(65537, 1).len(), 65569);
    assert_eq!(seal(131072, 1).len(), 131104);
    assert_eq!(open(seal(65536, 1), 1).unwrap().len(), 65536);
}

#[test]
fn wrong_dir_refused() {
    assert!(open(seal(5, 1), 2).is_err());
    assert!(open(seal(5, 2), 1).is_err());
    assert!(open(seal(70000, 1), 2).is_err());

    assert!(encrypt_stream(&mut Cursor::new(plaintext(5)), &mut Vec::new(), &key(), 0).is_err());
    assert!(encrypt_stream(&mut Cursor::new(plaintext(5)), &mut Vec::new(), &key(), 3).is_err());

    assert!(decrypt_stream(&mut Cursor::new(seal(5, 1)), &mut Vec::new(), &key(), 0).is_err());
    assert!(decrypt_stream(&mut Cursor::new(seal(5, 1)), &mut Vec::new(), &key(), 3).is_err());
}

#[test]
fn wrong_key_refused() {
    let mut k = key();
    k[0] ^= 1;
    assert!(decrypt_stream(&mut Cursor::new(seal(5, 1)), &mut Vec::new(), &k, 1).is_err());

    let short_key = key()[..31].to_vec();
    let long_key = [key().as_slice(), &[0u8]].concat();
    assert!(encrypt_stream(&mut Cursor::new(plaintext(5)), &mut Vec::new(), &short_key, 1).is_err());
    assert!(encrypt_stream(&mut Cursor::new(plaintext(5)), &mut Vec::new(), &long_key, 1).is_err());
    assert!(decrypt_stream(&mut Cursor::new(seal(5, 1)), &mut Vec::new(), &short_key, 1).is_err());
    assert!(decrypt_stream(&mut Cursor::new(seal(5, 1)), &mut Vec::new(), &long_key, 1).is_err());
}
