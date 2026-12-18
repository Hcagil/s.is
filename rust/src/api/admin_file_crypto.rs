use sha2::Digest;
use chacha20poly1305::KeyInit;
use flutter_rust_bridge::frb;
use std::io::{BufReader, BufWriter, Read};

const CHUNK: usize = 65536;
const TAG: usize = 16;
const SEALED_CHUNK: usize = CHUNK + TAG;
const MAX_PLAIN: u64 = 26_214_400;

#[allow(dead_code)]
pub(crate) fn chunk_nonce(last: bool, counter: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    if last {
        nonce[3] = 1;
    }
    nonce[4..12].copy_from_slice(&counter.to_be_bytes());
    nonce
}

#[allow(dead_code)]
pub(crate) fn chunk_aad(dir: u8) -> Result<[u8; 8], String> {
    if dir != 1 && dir != 2 {
        return Err("invalid request".to_string());
    }
    let mut aad = [0u8; 8];
    aad[..7].copy_from_slice(b"sis-af1");
    aad[7] = dir;
    Ok(aad)
}

#[allow(dead_code)]
pub(crate) fn expected_csize(size: u64) -> u64 {
    let chunks = size.div_ceil(CHUNK as u64).max(1);
    size + 16 * chunks
}

#[allow(dead_code)]
pub(crate) fn hex_lower(b: &[u8]) -> String {
    b.iter().map(|byte| format!("{:02x}", byte)).collect()
}

#[allow(dead_code)]
pub(crate) fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut result: u8 = 0;
    for (x, y) in a.iter().zip(b.iter()) {
        result |= x ^ y;
    }
    result == 0
}

#[allow(dead_code)]
pub(crate) fn fill(r: &mut impl std::io::Read, buf: &mut [u8]) -> std::io::Result<usize> {
    let mut total = 0;
    while total < buf.len() {
        match r.read(&mut buf[total..]) {
            Ok(0) => break,
            Ok(n) => total += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    Ok(total)
}

#[allow(dead_code)]
pub(crate) fn cipher_for(key: &[u8]) -> Result<chacha20poly1305::ChaCha20Poly1305, String> {
    if key.len() != 32 {
        return Err("invalid key length".to_string());
    }
    chacha20poly1305::ChaCha20Poly1305::new_from_slice(key)
        .map_err(|_| "invalid key length".to_string())
}

#[frb(non_opaque)]
pub struct AdminFileSealed {
    pub csize: u64,
    pub digest: String,
}

#[frb(ignore)]
pub fn encrypt_stream(input: &mut impl std::io::Read, output: &mut impl std::io::Write, key: &[u8], dir: u8) -> Result<AdminFileSealed, String> {
    let cipher = cipher_for(key)?;
    let aad = chunk_aad(dir)?;
    let mut hasher = sha2::Sha256::new();
    let mut cur = vec![0u8; CHUNK];
    let mut next = vec![0u8; CHUNK];
    let mut n_cur = fill(input, &mut cur).map_err(|_| "io failed".to_string())?;
    let mut counter: u64 = 0;
    let mut total_plain: u64 = 0;
    loop {
        let n_next = if n_cur == CHUNK {
            fill(input, &mut next).map_err(|_| "io failed".to_string())?
        } else {
            0
        };
        let last = n_next == 0;
        let sealed = chacha20poly1305::aead::Aead::encrypt(
            &cipher,
            &chacha20poly1305::Nonce::from(chunk_nonce(last, counter)),
            chacha20poly1305::aead::Payload {
                msg: &cur[..n_cur],
                aad: &aad,
            },
        )
        .map_err(|_| "invalid request")?;
        hasher.update(&sealed);
        output.write_all(&sealed).map_err(|_| "io failed".to_string())?;
        total_plain += n_cur as u64;
        counter += 1;
        if last {
            break;
        }
        std::mem::swap(&mut cur, &mut next);
        n_cur = n_next;
    }
    if total_plain > MAX_PLAIN {
        return Err("invalid request".to_string());
    }
    output.flush().map_err(|_| "io failed".to_string())?;
    Ok(AdminFileSealed {
        csize: expected_csize(total_plain),
        digest: hex_lower(&hasher.finalize()),
    })
}

#[frb(ignore)]
pub fn decrypt_stream(input: &mut impl std::io::Read, output: &mut impl std::io::Write, key: &[u8], dir: u8) -> Result<u64, String> {
    let cipher = cipher_for(key)?;
    let aad = chunk_aad(dir)?;
    let mut cur = vec![0u8; SEALED_CHUNK];
    let mut next = vec![0u8; SEALED_CHUNK];
    let mut n_cur = fill(input, &mut cur).map_err(|_| "io failed".to_string())?;
    let mut counter: u64 = 0;
    let mut total: u64 = 0;
    loop {
        let n_next = if n_cur == SEALED_CHUNK {
            fill(input, &mut next).map_err(|_| "io failed".to_string())?
        } else {
            0
        };
        let last = n_next == 0;
        if n_cur < TAG {
            return Err("invalid request".to_string());
        }
        let plain = chacha20poly1305::aead::Aead::decrypt(
            &cipher,
            &chacha20poly1305::Nonce::from(chunk_nonce(last, counter)),
            chacha20poly1305::aead::Payload {
                msg: &cur[..n_cur],
                aad: &aad,
            },
        )
        .map_err(|_| "invalid request".to_string())?;
        output.write_all(&plain).map_err(|_| "io failed".to_string())?;
        total += plain.len() as u64;
        if total > MAX_PLAIN {
            return Err("invalid request".to_string());
        }
        counter += 1;
        if last {
            break;
        }
        std::mem::swap(&mut cur, &mut next);
        n_cur = n_next;
    }
    output.flush().map_err(|_| "io failed".to_string())?;
    Ok(total)
}

pub async fn admin_file_decrypt(src_path: String, dst_path: String, key: Vec<u8>, dir: u8, csize: u64, digest: String) -> Result<u64, String> {
    let src_file = std::fs::File::open(&src_path).map_err(|_| "io failed".to_string())?;
    let actual_csize = src_file.metadata().map_err(|_| "io failed".to_string())?.len();
    if actual_csize != csize {
        return Err("invalid request".to_string());
    }
    let mut hasher = sha2::Sha256::new();
    let mut buf = [0u8; 65536];
    let mut reader = std::io::BufReader::new(src_file);
    loop {
        let n = reader.read(&mut buf).map_err(|_| "io failed".to_string())?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let computed_hex = hex_lower(&hasher.finalize());
    if !ct_eq(computed_hex.as_bytes(), digest.as_bytes()) {
        return Err("invalid request".to_string());
    }
    let src_file = std::fs::File::open(&src_path).map_err(|_| "io failed".to_string())?;
    let dst_file = std::fs::File::create(&dst_path).map_err(|_| "io failed".to_string())?;
    let mut reader = BufReader::new(src_file);
    let mut writer = BufWriter::new(dst_file);
    let plain = decrypt_stream(&mut reader, &mut writer, &key, dir);
    let plain = match plain {
        Ok(p) => p,
        Err(e) => {
            let _ = std::fs::remove_file(&dst_path);
            return Err(e);
        }
    };
    if expected_csize(plain) != csize {
        let _ = std::fs::remove_file(&dst_path);
        return Err("invalid request".to_string());
    }
    Ok(plain)
}

pub async fn admin_file_encrypt(src_path: String, dst_path: String, key: Vec<u8>, dir: u8) -> Result<AdminFileSealed, String> {
    let src_file = std::fs::File::open(&src_path).map_err(|_| "io failed".to_string())?;
    let dst_file = std::fs::File::create(&dst_path).map_err(|_| "io failed".to_string())?;
    let mut reader = BufReader::new(src_file);
    let mut writer = BufWriter::new(dst_file);
    let result = encrypt_stream(&mut reader, &mut writer, &key, dir);
    if result.is_err() {
        let _ = std::fs::remove_file(&dst_path);
    }
    result
}
