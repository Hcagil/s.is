//! Locks the files of a private chat (photos, videos, voice notes, documents and their small pictures).
//! Every message has its own random key; it travels only inside the Olm-locked envelope of that message.
//! Layout: 19 random bytes, then the STREAM construction (RustCrypto aead-stream, BE32) over XChaCha20-Poly1305 with 64 KiB chunks.
//! The purpose text names the file's part, so the server cannot serve one part of a message as another.
use aead_stream::{DecryptorBE32, EncryptorBE32};
use chacha20poly1305::aead::Payload;
use chacha20poly1305::{KeyInit, XChaCha20Poly1305};
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Write};

const KEY: usize = 32;
const HEAD: usize = 19;
const TAG: usize = 16;
const CHUNK: usize = 65536;
/// The largest file the app sends; a longer one is refused instead of filling the phone.
const MAX_PLAIN: u64 = 2 * 1024 * 1024 * 1024;

/// Which file of the message a blob is.
#[derive(Clone, Copy)]
pub enum ChatFilePart {
    /// The photo, video, voice note or document itself.
    Main,
    /// The small copy the bubble shows.
    Small,
    /// The picture of the notification, and a video's cover.
    Notice,
}

fn aad(part: ChatFilePart) -> &'static [u8] {
    match part {
        ChatFilePart::Main => b"sis-cf1 main",
        ChatFilePart::Small => b"sis-cf1 small",
        ChatFilePart::Notice => b"sis-cf1 notice",
    }
}

fn cipher(key: &[u8]) -> Result<XChaCha20Poly1305, String> {
    XChaCha20Poly1305::new_from_slice(key).map_err(|_| "invalid key".to_string())
}

/// Reads until [buf] is full or the input ends.
fn fill(r: &mut impl Read, buf: &mut [u8]) -> Result<usize, String> {
    let mut n = 0;
    while n < buf.len() {
        match r.read(&mut buf[n..]) {
            Ok(0) => break,
            Ok(k) => n += k,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(_) => return Err("read failed".to_string()),
        }
    }
    Ok(n)
}

pub(crate) fn lock_stream(
    key: &[u8],
    part: ChatFilePart,
    input: &mut impl Read,
    out: &mut impl Write,
) -> Result<(), String> {
    let cipher = cipher(key)?;
    let mut head = [0u8; HEAD];
    getrandom::fill(&mut head).map_err(|_| "random failed".to_string())?;
    let put = |out: &mut dyn Write, b: &[u8]| out.write_all(b).map_err(|_| "write failed".to_string());
    put(out, &head)?;
    let mut stream = EncryptorBE32::from_aead(cipher, &head.into());
    let (mut now, mut next) = (vec![0u8; CHUNK], vec![0u8; CHUNK]);
    let mut n = fill(input, &mut now)?;
    let mut total = n as u64;
    loop {
        // One chunk ahead: the last one is sealed as the last, so a cut file never opens.
        let m = if n == CHUNK { fill(input, &mut next)? } else { 0 };
        total += m as u64;
        if total > MAX_PLAIN {
            return Err("too big".to_string());
        }
        let msg = Payload { msg: &now[..n], aad: aad(part) };
        if m == 0 {
            let sealed = stream.encrypt_last(msg).map_err(|_| "lock failed".to_string());
            crate::c_api::wipe(&mut now);
            crate::c_api::wipe(&mut next);
            return put(out, &sealed?);
        }
        put(out, &stream.encrypt_next(msg).map_err(|_| "lock failed".to_string())?)?;
        std::mem::swap(&mut now, &mut next);
        n = m;
    }
}

/// Writes one opened chunk and wipes it.
fn put_plain(mut plain: Vec<u8>, total: &mut u64, out: &mut impl Write) -> Result<(), String> {
    *total += plain.len() as u64;
    let result = if *total > MAX_PLAIN {
        Err("too big".to_string())
    } else {
        out.write_all(&plain).map_err(|_| "write failed".to_string())
    };
    crate::c_api::wipe(&mut plain);
    result
}

pub(crate) fn open_stream(
    key: &[u8],
    part: ChatFilePart,
    input: &mut impl Read,
    out: &mut impl Write,
) -> Result<(), String> {
    let cipher = cipher(key)?;
    let bad = || "does not open".to_string();
    let mut head = [0u8; HEAD];
    if fill(input, &mut head)? != HEAD {
        return Err(bad());
    }
    let mut stream = DecryptorBE32::from_aead(cipher, &head.into());
    let (mut now, mut next) = (vec![0u8; CHUNK + TAG], vec![0u8; CHUNK + TAG]);
    let mut n = fill(input, &mut now)?;
    let mut total = 0u64;
    loop {
        let m = if n == CHUNK + TAG { fill(input, &mut next)? } else { 0 };
        let msg = Payload { msg: &now[..n], aad: aad(part) };
        if m == 0 {
            let plain = stream.decrypt_last(msg).map_err(|_| bad())?;
            return put_plain(plain, &mut total, out);
        }
        let plain = stream.decrypt_next(msg).map_err(|_| bad())?;
        put_plain(plain, &mut total, out)?;
        std::mem::swap(&mut now, &mut next);
        n = m;
    }
}

/// A new key for the files of one message: 32 random bytes.
pub fn chat_file_key() -> Result<Vec<u8>, String> {
    let mut buf = vec![0u8; KEY];
    getrandom::fill(&mut buf).map_err(|_| "random failed".to_string())?;
    Ok(buf)
}

/// Locks [plain], which stays in memory (photos, voice notes, small pictures).
pub fn chat_file_lock(mut key: Vec<u8>, part: ChatFilePart, mut plain: Vec<u8>) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(HEAD + plain.len() + TAG * (plain.len() / CHUNK + 1));
    let result = lock_stream(&key, part, &mut plain.as_slice(), &mut out);
    crate::c_api::wipe(&mut key);
    crate::c_api::wipe(&mut plain);
    result.map(|_| out)
}

/// Opens what [chat_file_lock] or [chat_file_lock_path] made. An error for a wrong key or part, and for changed, cut, longer or reordered bytes; never a part of the content.
pub fn chat_file_open(mut key: Vec<u8>, part: ChatFilePart, sealed: Vec<u8>) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(sealed.len());
    let result = open_stream(&key, part, &mut sealed.as_slice(), &mut out);
    crate::c_api::wipe(&mut key);
    if let Err(e) = result {
        crate::c_api::wipe(&mut out);
        return Err(e);
    }
    Ok(out)
}

/// Runs [work] from the file [input] into [output]; [output] appears only when everything worked.
fn through_files(
    input: &str,
    output: &str,
    work: impl FnOnce(&mut BufReader<File>, &mut BufWriter<File>) -> Result<(), String>,
) -> Result<(), String> {
    let mut r = BufReader::new(File::open(input).map_err(|_| "read failed".to_string())?);
    let part = format!("{output}.part");
    let result = File::create(&part).map_err(|_| "write failed".to_string()).and_then(|f| {
        let mut w = BufWriter::new(f);
        work(&mut r, &mut w)?;
        w.flush().map_err(|_| "write failed".to_string())?;
        w.get_ref().sync_all().map_err(|_| "write failed".to_string())
    });
    let result = result.and_then(|_| std::fs::rename(&part, output).map_err(|_| "write failed".to_string()));
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    result
}

/// Locks the file [input] into [output] in small steps, for videos and big documents.
pub fn chat_file_lock_path(mut key: Vec<u8>, part: ChatFilePart, input: String, output: String) -> Result<(), String> {
    let result = through_files(&input, &output, |r, w| lock_stream(&key, part, r, w));
    crate::c_api::wipe(&mut key);
    result
}

/// Opens the file [input] into [output]. On an error no [output] is left behind.
pub fn chat_file_open_path(mut key: Vec<u8>, part: ChatFilePart, input: String, output: String) -> Result<(), String> {
    let result = through_files(&input, &output, |r, w| open_stream(&key, part, r, w));
    crate::c_api::wipe(&mut key);
    result
}
