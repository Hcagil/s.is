use flutter_rust_bridge::frb;
use sha2::Digest;
use chacha20poly1305::aead::Aead;
use chacha20poly1305::KeyInit;
use chacha20poly1305::{XChaCha20Poly1305, XNonce};

// Every purpose text of the backup, in one place.
mod purpose {
    pub const ROW_KEY: &[u8] = b"sis-bk1 row";
    pub const KEY_ID: &[u8] = b"sis-bk1 id";
    pub const ROW_AAD: &[u8] = b"sis-bk1";
}

const KEY_LEN: usize = 32;
const KEY_ID_LEN: usize = 16;

fn random32() -> Result<Vec<u8>, String> {
    let mut buf = [0u8; KEY_LEN];
    getrandom::fill(&mut buf).map_err(|_| "random failed".to_string())?;
    let out = buf.to_vec();
    crate::c_api::wipe(&mut buf);
    Ok(out)
}

fn expand(key: &[u8], info: &[u8], out: &mut [u8]) -> Result<(), String> {
    if key.len() != KEY_LEN {
        return Err("invalid key".to_string());
    }
    let hkdf = hkdf::Hkdf::<sha2::Sha256>::new(None, key);
    hkdf.expand(info, out).map_err(|_| "invalid key".to_string())
}

/// A new backup key: 32 random bytes.
#[frb(sync)]
pub fn backup_make_key() -> Result<Vec<u8>, String> {
    random32()
}

/// The 16-byte name of a backup key; it gives nothing away about the key.
#[frb(sync)]
pub fn backup_key_id(mut key: Vec<u8>) -> Result<Vec<u8>, String> {
    let mut kid = [0u8; KEY_ID_LEN];
    let result = expand(&key, purpose::KEY_ID, &mut kid);
    crate::c_api::wipe(&mut key);
    result?;
    Ok(kid.to_vec())
}

#[frb(non_opaque)]
pub struct BackupKeyHalves {
    pub d: Vec<u8>,
    pub s: Vec<u8>,
}

fn xor32(a: &[u8], b: &[u8]) -> Result<Vec<u8>, String> {
    if a.len() != KEY_LEN || b.len() != KEY_LEN {
        return Err("invalid key".to_string());
    }
    Ok(a.iter().zip(b.iter()).map(|(x, y)| x ^ y).collect())
}

// Separate from backup_split_key so that the fixed example can choose d.
#[frb(ignore)]
pub(crate) fn split_with_d(key: &[u8], d: Vec<u8>) -> Result<BackupKeyHalves, String> {
    let s = xor32(key, &d)?;
    Ok(BackupKeyHalves { d, s })
}

/// Splits the key into two halves; each alone says nothing about it.
#[frb(sync)]
pub fn backup_split_key(mut key: Vec<u8>) -> Result<BackupKeyHalves, String> {
    let result = random32().and_then(|d| split_with_d(&key, d));
    crate::c_api::wipe(&mut key);
    result
}

/// The key again from its two halves.
#[frb(sync)]
pub fn backup_join_key(mut d: Vec<u8>, mut s: Vec<u8>) -> Result<Vec<u8>, String> {
    let result = xor32(&d, &s);
    crate::c_api::wipe(&mut d);
    crate::c_api::wipe(&mut s);
    result
}

/// The hash the server compares: of the locked message text exactly as the server stores it.
#[frb(sync)]
pub fn backup_text_hash(ciphertext: String) -> Vec<u8> {
    sha2::Sha256::digest(ciphertext.as_bytes()).to_vec()
}

/// What a saved row can be: a chat message or a reaction to one.
/// More kinds (a group session key) come later.
#[derive(Clone, Copy, PartialEq)]
pub enum BackupRowKind {
    Message,
    Reaction,
}

fn kind_byte(kind: BackupRowKind) -> u8 {
    match kind {
        BackupRowKind::Message => 1,
        BackupRowKind::Reaction => 2,
        // 3 is kept for a group session key.
    }
}

/// What a saved row is bound to.
/// `actor` is who reacted; it is the all-zeros id for the message itself.
/// `sender` is the message's sender, also for a reaction. `hash` is the SHA-256
/// of the locked text saved: the message's, or the reaction's own.
#[frb(non_opaque)]
pub struct BackupRowBinding {
    pub owner: String,
    pub version: i64,
    pub chat: String,
    pub message: String,
    pub sender: String,
    pub kind: BackupRowKind,
    pub actor: String,
    pub hash: Vec<u8>,
}

fn uuid_bytes(s: &str) -> Option<[u8; 16]> {
    let b = s.as_bytes();
    if b.len() != 36 {
        return None;
    }
    let mut out = [0u8; 16];
    let mut j = 0;
    for (i, &c) in b.iter().enumerate() {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if c != b'-' {
                return None;
            }
            continue;
        }
        let v = match c {
            b'0'..=b'9' => c - b'0',
            b'a'..=b'f' => c - b'a' + 10,
            b'A'..=b'F' => c - b'A' + 10,
            _ => return None,
        };
        if j % 2 == 0 {
            out[j / 2] = v << 4;
        } else {
            out[j / 2] |= v;
        }
        j += 1;
    }
    Some(out)
}

fn aad(b: &BackupRowBinding) -> Option<Vec<u8>> {
    let owner = uuid_bytes(&b.owner)?;
    let chat = uuid_bytes(&b.chat)?;
    let message = uuid_bytes(&b.message)?;
    let sender = uuid_bytes(&b.sender)?;
    let actor = uuid_bytes(&b.actor)?;
    if b.hash.len() != 32 {
        return None;
    }
    let zero = [0u8; 16];
    match b.kind {
        BackupRowKind::Message if actor != zero => return None,
        BackupRowKind::Reaction if actor == zero => return None,
        _ => {}
    }
    let mut out = Vec::with_capacity(128);
    out.extend_from_slice(purpose::ROW_AAD);
    out.extend_from_slice(&owner);
    out.extend_from_slice(&b.version.to_be_bytes());
    out.extend_from_slice(&chat);
    out.extend_from_slice(&message);
    out.extend_from_slice(&sender);
    out.push(kind_byte(b.kind));
    out.extend_from_slice(&actor);
    out.extend_from_slice(&b.hash);
    Some(out)
}

const FORMAT_1: u8 = 1;
const NONCE_LEN: usize = 24;
const MAX_PADDED: usize = 51200;

fn padded_len(data_len: usize) -> usize {
    if data_len <= 256 {
        256
    } else if data_len <= 512 {
        512
    } else {
        data_len.div_ceil(1024) * 1024
    }
}

#[frb(ignore)]
pub(crate) fn lock_with_nonce(
    key: &[u8],
    binding: &BackupRowBinding,
    content: &[u8],
    nonce: [u8; NONCE_LEN],
) -> Result<Vec<u8>, String> {
    let ad = aad(binding).ok_or_else(|| "cannot lock".to_string())?;
    if content.len() > MAX_PADDED - 4 {
        return Err("cannot lock".to_string());
    }
    let mut row_key = [0u8; KEY_LEN];
    if expand(key, purpose::ROW_KEY, &mut row_key).is_err() {
        crate::c_api::wipe(&mut row_key);
        return Err("cannot lock".to_string());
    }
    let total = padded_len(4 + content.len());
    let mut plain = Vec::with_capacity(total);
    plain.extend_from_slice(&(content.len() as u32).to_be_bytes());
    plain.extend_from_slice(content);
    plain.resize(total, 0);
    let result = XChaCha20Poly1305::new_from_slice(&row_key)
        .map_err(|_| "cannot lock".to_string())
        .and_then(|cipher| {
            cipher
                .encrypt(
                    &XNonce::from(nonce),
                    chacha20poly1305::aead::Payload {
                        msg: &plain,
                        aad: &ad,
                    },
                )
                .map_err(|_| "cannot lock".to_string())
        });
    crate::c_api::wipe(&mut row_key);
    crate::c_api::wipe(&mut plain);
    let sealed = result?;
    let mut row = Vec::with_capacity(1 + NONCE_LEN + sealed.len());
    row.push(FORMAT_1);
    row.extend_from_slice(&nonce);
    row.extend_from_slice(&sealed);
    Ok(row)
}

/// Locks one backup row with a fresh random nonce; the key and content are wiped on every path.
#[frb(sync)]
pub fn backup_lock_row(
    mut key: Vec<u8>,
    binding: BackupRowBinding,
    mut content: Vec<u8>,
) -> Result<Vec<u8>, String> {
    let mut nonce = [0u8; NONCE_LEN];
    let result = match getrandom::fill(&mut nonce) {
        Ok(()) => lock_with_nonce(&key, &binding, &content, nonce),
        Err(_) => Err("cannot lock".to_string()),
    };
    crate::c_api::wipe(&mut key);
    crate::c_api::wipe(&mut content);
    result
}

fn open_inner(key: &[u8], binding: &BackupRowBinding, row: &[u8]) -> Option<Vec<u8>> {
    let too_long = row.len() > 1 + NONCE_LEN + MAX_PADDED + 16;
    if too_long || row.len() < 1 + NONCE_LEN + 16 + 4 || row[0] != FORMAT_1 {
        return None;
    }
    let ad = aad(binding)?;
    let mut row_key = [0u8; KEY_LEN];
    if expand(key, purpose::ROW_KEY, &mut row_key).is_err() {
        crate::c_api::wipe(&mut row_key);
        return None;
    }
    let mut nonce = [0u8; NONCE_LEN];
    nonce.copy_from_slice(&row[1..1 + NONCE_LEN]);
    let sealed = &row[1 + NONCE_LEN..];
    let decrypted = XChaCha20Poly1305::new_from_slice(&row_key)
        .ok()
        .and_then(|cipher| {
            cipher
                .decrypt(
                    &XNonce::from(nonce),
                    chacha20poly1305::aead::Payload {
                        msg: sealed,
                        aad: &ad,
                    },
                )
                .ok()
        });
    crate::c_api::wipe(&mut row_key);
    let mut plain = decrypted?;
    let content = if plain.len() < 4 {
        None
    } else {
        let len = u32::from_be_bytes([plain[0], plain[1], plain[2], plain[3]]) as usize;
        if len > plain.len() - 4 || plain[4 + len..].iter().any(|&b| b != 0) {
            None
        } else {
            Some(plain[4..4 + len].to_vec())
        }
    };
    crate::c_api::wipe(&mut plain);
    content
}

/// Opens one backup row; every failure returns the same error with no detail.
#[frb(sync)]
pub fn backup_open_row(
    mut key: Vec<u8>,
    binding: BackupRowBinding,
    row: Vec<u8>,
) -> Result<Vec<u8>, String> {
    let opened = open_inner(&key, &binding, &row);
    crate::c_api::wipe(&mut key);
    opened.ok_or_else(|| "cannot open".to_string())
}
