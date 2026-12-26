use crate::api::backup_crypto::*;
use serde_json::Value;
use hkdf::Hkdf;
use sha2::Sha256;
use chacha20poly1305::{KeyInit, XChaCha20Poly1305, XNonce};
use chacha20poly1305::aead::{Aead, Payload};

#[test]
fn vector_key_id_and_hash() {
    let v = vectors();
    let k_hex = v["k_hex"].as_str().unwrap();
    let key_id_hex = v["key_id_hex"].as_str().unwrap();
    let locked_text = v["row"]["locked_text"].as_str().unwrap();
    let hash_hex = v["row"]["hash_hex"].as_str().unwrap();

    let k = unhex(k_hex);
    let key_id = backup_key_id(k.clone()).unwrap();
    assert_eq!(key_id, unhex(key_id_hex));
    assert_eq!(key_id.len(), 16);

    let text_hash = backup_text_hash(locked_text.to_string());
    assert_eq!(text_hash, unhex(hash_hex));
}

#[test]
fn vector_halves_join() {
    let v = vectors();
    let d_hex = v["d_hex"].as_str().unwrap();
    let s_hex = v["s_hex"].as_str().unwrap();
    let k_hex = v["k_hex"].as_str().unwrap();

    let d = unhex(d_hex);
    let s = unhex(s_hex);
    let k = unhex(k_hex);

    assert_eq!(backup_join_key(d.clone(), s.clone()).unwrap(), k);
    assert_eq!(backup_join_key(s.clone(), d.clone()).unwrap(), k);

    let xor: Vec<u8> = d.iter().zip(s.iter()).map(|(a, b)| a ^ b).collect();
    assert_eq!(xor, k);
}

#[test]
fn vector_row_opens() {
    let v = vectors();
    let row_hex = v["row"]["row_hex"].as_str().unwrap();
    let content_str = v["row"]["content"].as_str().unwrap();
    let content_bytes = content_str.as_bytes();

    let k_hex = v["k_hex"].as_str().unwrap();
    let k = unhex(k_hex);

    let binding = binding();
    let row_bytes = unhex(row_hex);

    let opened = backup_open_row(k.clone(), binding, row_bytes).unwrap();
    assert_eq!(opened, content_bytes);
}

#[test]
fn vector_row_matches_contract() {
    let v = vectors();
    let nonce_hex = v["row"]["nonce_hex"].as_str().unwrap();
    let row_hex = v["row"]["row_hex"].as_str().unwrap();
    let content_str = v["row"]["content"].as_str().unwrap();
    let content_bytes = content_str.as_bytes();

    let k_hex = v["k_hex"].as_str().unwrap();
    let k = unhex(k_hex);

    let binding = binding();
    let nonce = unhex(nonce_hex);

    let sealed = seal(&k, &binding, content_bytes, &nonce);
    assert_eq!(sealed, unhex(row_hex));
    assert_eq!(aad(&binding).len(), 128);
}

/// Convert a hex string to a byte vector.
pub(crate) fn unhex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

/// Load the test vectors from the JSON file.
pub(crate) fn vectors() -> Value {
    serde_json::from_str(include_str!("../testdata/backup_vectors.json")).unwrap()
}

/// Construct a `BackupRowBinding` from the test vectors.
pub(crate) fn binding() -> BackupRowBinding {
    let vectors = vectors();
    let row = vectors["row"].as_object().unwrap();
    BackupRowBinding {
        owner: row["owner"].as_str().unwrap().to_string(),
        chat: row["chat"].as_str().unwrap().to_string(),
        message: row["message"].as_str().unwrap().to_string(),
        sender: row["sender"].as_str().unwrap().to_string(),
        actor: row["actor"].as_str().unwrap().to_string(),
        version: row["version"].as_i64().unwrap(),
        kind: BackupRowKind::Message,
        hash: unhex(row["hash_hex"].as_str().unwrap()),
    }
}

/// Convert a UUID string (with or without dashes) to a byte vector.
pub(crate) fn uuid(s: &str) -> Vec<u8> {
    unhex(&s.replace('-', ""))
}

/// Build the Additional Authenticated Data (AAD) for encryption.
pub(crate) fn aad(b: &BackupRowBinding) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(b"sis-bk1");
    out.extend_from_slice(&uuid(&b.owner));
    out.extend_from_slice(&b.version.to_be_bytes());
    out.extend_from_slice(&uuid(&b.chat));
    out.extend_from_slice(&uuid(&b.message));
    out.extend_from_slice(&uuid(&b.sender));
    out.push(match b.kind {
        BackupRowKind::Message => 1,
        BackupRowKind::Reaction => 2,
    });
    out.extend_from_slice(&uuid(&b.actor));
    out.extend_from_slice(&b.hash);
    out
}

/// Pad the content to a multiple of 256, 512, or 1024 bytes.
pub(crate) fn pad(content: &[u8]) -> Vec<u8> {
    let len = content.len() as u32;
    let mut out = Vec::new();
    out.extend_from_slice(&len.to_be_bytes());
    out.extend_from_slice(content);
    let n = 4 + content.len();
    let size = if n <= 256 {
        256
    } else if n <= 512 {
        512
    } else {
        ((n + 1023) / 1024) * 1024
    };
    out.resize(size, 0);
    out
}

/// Derive a ChaCha20-Poly1305 key from the master key.
pub(crate) fn cipher(k: &[u8]) -> XChaCha20Poly1305 {
    let mut out = [0u8; 32];
    Hkdf::<Sha256>::new(None, k)
        .expand(b"sis-bk1 row", &mut out)
        .unwrap();
    XChaCha20Poly1305::new_from_slice(&out).unwrap()
}

/// Encrypt the content and prepend a version byte and nonce.
pub(crate) fn seal(k: &[u8], b: &BackupRowBinding, content: &[u8], nonce: &[u8]) -> Vec<u8> {
    let n = XNonce::try_from(nonce).unwrap();
    let ct = cipher(k)
        .encrypt(&n, Payload {
            msg: &pad(content),
            aad: &aad(b),
        })
        .unwrap();
    let mut out = Vec::new();
    out.push(1u8);
    out.extend_from_slice(nonce);
    out.extend_from_slice(&ct);
    out
}

/// Decrypt a sealed row, returning `None` on failure.
pub(crate) fn unseal(k: &[u8], b: &BackupRowBinding, row: &[u8]) -> Option<Vec<u8>> {
    let n = XNonce::try_from(&row[1..25]).unwrap();
    cipher(k)
        .decrypt(&n, Payload {
            msg: &row[25..],
            aad: &aad(b),
        })
        .ok()
}
