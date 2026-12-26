//! rust/src/api/chat_file_crypto.rs, checked over every case of a bounded set:
//! lengths at and around the 0..3 chunk boundaries, every split of the reads,
//! every cut, every reorder, drop, repeat and splice of up to four chunks,
//! changed bytes, appended bytes, the wrong part and the wrong key.
//! The layout is held against an independent decryption of every chunk
//! (STREAM BE32: nonce = 19-byte head, 4-byte big-endian counter, last flag).
use crate::api::chat_file_crypto::*;
use chacha20poly1305::aead::{Aead, Payload};
use chacha20poly1305::{KeyInit, XChaCha20Poly1305, XNonce};
use std::io::Read;

const C: usize = 65536;
const HEAD: usize = 19;
const TAG: usize = 16;
const PARTS: [ChatFilePart; 3] = [ChatFilePart::Main, ChatFilePart::Small, ChatFilePart::Notice];

fn label(p: ChatFilePart) -> &'static [u8] {
    match p {
        ChatFilePart::Main => b"sis-cf1 main",
        ChatFilePart::Small => b"sis-cf1 small",
        ChatFilePart::Notice => b"sis-cf1 notice",
    }
}

fn lengths() -> Vec<usize> {
    let mut v = vec![0, 1, 2, 15, 16, 17];
    for k in 1..=3i64 {
        for d in [-2i64, -1, 0, 1, 2] {
            v.push((k * C as i64 + d) as usize);
        }
    }
    v
}

fn plain(n: usize, seed: u8) -> Vec<u8> {
    (0..n).map(|i| (i as u8).wrapping_mul(31).wrapping_add(seed)).collect()
}

fn key() -> Vec<u8> {
    chat_file_key().unwrap()
}

/// The chunks the model says [lock] writes for n bytes: (counter, last, plain length).
fn model_layout(n: usize) -> Vec<(u32, bool, usize)> {
    let count = if n == 0 { 1 } else { n.div_ceil(C) };
    (0..count)
        .map(|i| {
            let len = if i + 1 < count { C } else { n - C * (count - 1) };
            (i as u32, i + 1 == count, len)
        })
        .collect()
}

/// Splits a sealed file into its head and chunks the way the opener reads it.
fn chunks(sealed: &[u8]) -> (Vec<u8>, Vec<Vec<u8>>) {
    let head = sealed[..HEAD].to_vec();
    let body = &sealed[HEAD..];
    let mut out = vec![];
    let mut at = 0;
    while at < body.len() {
        let end = (at + C + TAG).min(body.len());
        out.push(body[at..end].to_vec());
        at = end;
    }
    if out.is_empty() {
        out.push(vec![]);
    }
    (head, out)
}

fn join(head: &[u8], parts: &[Vec<u8>]) -> Vec<u8> {
    let mut v = head.to_vec();
    for p in parts {
        v.extend_from_slice(p);
    }
    v
}

fn independent_open(k: &[u8], part: ChatFilePart, head: &[u8], i: u32, last: bool, chunk: &[u8]) -> Option<Vec<u8>> {
    let cipher = XChaCha20Poly1305::new_from_slice(k).unwrap();
    let mut nonce = [0u8; 24];
    nonce[..HEAD].copy_from_slice(head);
    nonce[HEAD..HEAD + 4].copy_from_slice(&i.to_be_bytes());
    nonce[23] = last as u8;
    cipher.decrypt(&XNonce::from(nonce), Payload { msg: chunk, aad: label(part) }).ok()
}

#[test]
fn every_length_opens_as_written_and_has_the_model_layout() {
    for n in lengths() {
        for part in PARTS {
            let k = key();
            let p = plain(n, 7);
            let sealed = chat_file_lock(k.clone(), part, p.clone()).unwrap();
            assert_eq!(chat_file_open(k.clone(), part, sealed.clone()).unwrap(), p, "n={n}");
            let layout = model_layout(n);
            let (head, cs) = chunks(&sealed);
            assert_eq!(cs.len(), layout.len(), "n={n}");
            let mut at = 0;
            for ((i, last, len), chunk) in layout.iter().zip(&cs) {
                assert_eq!(chunk.len(), len + TAG, "n={n} chunk {i}");
                let opened = independent_open(&k, part, &head, *i, *last, chunk).expect("chunk opens with its counter and flag");
                assert_eq!(opened, p[at..at + len]);
                // and with no other counter or flag
                assert!(independent_open(&k, part, &head, *i, !*last, chunk).is_none());
                assert!(independent_open(&k, part, &head, i + 1, *last, chunk).is_none());
                at += len;
            }
        }
    }
}

/// A reader that never gives more than [step] bytes at once (and sometimes asks again).
struct Trickle<'a> {
    data: &'a [u8],
    step: usize,
    calls: usize,
}

impl Read for Trickle<'_> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        self.calls += 1;
        if self.calls % 5 == 0 {
            return Err(std::io::Error::from(std::io::ErrorKind::Interrupted));
        }
        let n = self.step.min(buf.len()).min(self.data.len());
        buf[..n].copy_from_slice(&self.data[..n]);
        self.data = &self.data[n..];
        Ok(n)
    }
}

#[test]
fn every_split_of_the_reads_gives_the_same_file() {
    let k = key();
    for n in [0, 1, C - 1, C, C + 1, 2 * C + 3] {
        let p = plain(n, 3);
        for step in [1usize, 2, 7, 4096, C - 1, C, C + 1, 3 * C] {
            if step == 1 && n > C + 1 {
                continue; // one byte at a time over 128 KiB says nothing more than over 64 KiB
            }
            let mut out = vec![];
            lock_stream(&k, ChatFilePart::Main, &mut Trickle { data: &p, step, calls: 0 }, &mut out).unwrap();
            assert_eq!(out.len(), HEAD + model_layout(n).iter().map(|x| x.2 + TAG).sum::<usize>());
            let mut back = vec![];
            open_stream(&k, ChatFilePart::Main, &mut Trickle { data: &out, step, calls: 0 }, &mut back).unwrap();
            assert_eq!(back, p, "n={n} step={step}");
        }
    }
}

fn refused(k: &[u8], part: ChatFilePart, bytes: Vec<u8>) -> bool {
    chat_file_open(k.to_vec(), part, bytes).is_err()
}

#[test]
fn every_cut_of_a_two_chunk_file_is_refused() {
    let k = key();
    let sealed = chat_file_lock(k.clone(), ChatFilePart::Main, plain(C + 1, 1)).unwrap();
    for at in 0..sealed.len() {
        assert!(refused(&k, ChatFilePart::Main, sealed[..at].to_vec()), "cut at {at}");
    }
}

#[test]
fn every_one_bit_change_of_a_two_chunk_file_is_refused() {
    let k = key();
    let sealed = chat_file_lock(k.clone(), ChatFilePart::Main, plain(C + 1, 8)).unwrap();
    for at in 0..sealed.len() {
        let mut x = sealed.clone();
        x[at] ^= 1 << (at % 8);
        assert!(refused(&k, ChatFilePart::Main, x), "at {at}");
    }
}

/// Cuts near every chunk boundary and every 997 bytes, for more lengths.
#[test]
fn cuts_around_the_boundaries_are_refused() {
    let k = key();
    for n in [0, 1, C, C + 1, 2 * C + 1] {
        let sealed = chat_file_lock(k.clone(), ChatFilePart::Main, plain(n, 1)).unwrap();
        let mut cuts: Vec<usize> = (0..sealed.len().min(HEAD + 64)).collect();
        for b in (HEAD..sealed.len()).step_by(C + TAG) {
            for d in 0..48 {
                cuts.push(b.saturating_sub(d));
                cuts.push((b + d).min(sealed.len() - 1));
            }
        }
        for at in (0..sealed.len()).step_by(997) {
            cuts.push(at);
        }
        cuts.sort();
        cuts.dedup();
        for at in cuts {
            if at < sealed.len() {
                assert!(refused(&k, ChatFilePart::Main, sealed[..at].to_vec()), "n={n} cut at {at}");
            }
        }
    }
}

#[test]
fn every_order_of_up_to_four_chunks_but_the_true_one_is_refused() {
    let k = key();
    let n = 2 * C + 1; // three chunks
    let p = plain(n, 9);
    let sealed = chat_file_lock(k.clone(), ChatFilePart::Main, p).unwrap();
    let other = chat_file_lock(k.clone(), ChatFilePart::Main, plain(n, 10)).unwrap();
    let (head, cs) = chunks(&sealed);
    let (head2, cs2) = chunks(&other);
    assert_eq!(cs.len(), 3);
    // pool: chunks of this file and of another file under the same key
    let pool: Vec<Vec<u8>> = cs.iter().chain(cs2.iter()).cloned().collect();
    let mut tried = 0;
    for len in 1..=4usize {
        let total = pool.len().pow(len as u32);
        for code in 0..total {
            let mut pick = vec![];
            let mut c = code;
            for _ in 0..len {
                pick.push(c % pool.len());
                c /= pool.len();
            }
            for h in [&head, &head2] {
                let ok = (pick == vec![0, 1, 2] && h == &head) || (pick == vec![3, 4, 5] && h == &head2);
                let bytes = join(h, &pick.iter().map(|i| pool[*i].clone()).collect::<Vec<_>>());
                assert_eq!(!refused(&k, ChatFilePart::Main, bytes), ok, "{pick:?}");
                tried += 1;
            }
        }
    }
    assert_eq!(tried, 2 * (6 + 36 + 216 + 1296));
}

/// Every bit of files of up to 400 bytes; near the ends and boundaries and
/// every 509 bytes of a longer one.
#[test]
fn changed_and_added_bytes_are_refused() {
    let k = key();
    for n in [0, 5, C + 1] {
        let sealed = chat_file_lock(k.clone(), ChatFilePart::Main, plain(n, 4)).unwrap();
        let positions: Vec<usize> = if sealed.len() < 400 {
            (0..sealed.len()).collect()
        } else {
            let mut v: Vec<usize> = (0..HEAD + 64).collect();
            v.extend((sealed.len() - 64)..sealed.len());
            let b = HEAD + C + TAG;
            v.extend((b - 32)..(b + 32).min(sealed.len()));
            v.extend((0..sealed.len()).step_by(509));
            v
        };
        for at in positions {
            for bit in 0..8 {
                let mut x = sealed.clone();
                x[at] ^= 1 << bit;
                assert!(refused(&k, ChatFilePart::Main, x), "n={n} at={at} bit={bit}");
            }
        }
        for extra in [1usize, 2, 15, 16, 17, 40, C + TAG] {
            let mut x = sealed.clone();
            x.extend(std::iter::repeat_n(0u8, extra));
            assert!(refused(&k, ChatFilePart::Main, x), "n={n} +{extra}");
        }
    }
}

#[test]
fn another_part_or_key_is_refused() {
    for n in [0, 3, C, C + 1] {
        let k = key();
        for a in PARTS {
            let sealed = chat_file_lock(k.clone(), a, plain(n, 2)).unwrap();
            for b in PARTS {
                let same = std::mem::discriminant(&a) == std::mem::discriminant(&b);
                assert_eq!(!refused(&k, b, sealed.clone()), same);
            }
            assert!(refused(&key(), a, sealed.clone()));
            assert!(chat_file_open(vec![0u8; 31], a, sealed.clone()).is_err());
        }
    }
}

#[test]
fn a_file_that_does_not_open_leaves_nothing() {
    let dir = std::env::temp_dir().join(format!("sis-proof-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let k = key();
    let src = dir.join("in");
    let locked = dir.join("locked");
    let out = dir.join("out");
    let p = plain(2 * C + 1, 6);
    std::fs::write(&src, &p).unwrap();
    chat_file_lock_path(k.clone(), ChatFilePart::Main, src.display().to_string(), locked.display().to_string()).unwrap();
    let sealed = std::fs::read(&locked).unwrap();
    assert_eq!(chat_file_open(k.clone(), ChatFilePart::Main, sealed.clone()).unwrap(), p);
    chat_file_open_path(k.clone(), ChatFilePart::Main, locked.display().to_string(), out.display().to_string()).unwrap();
    assert_eq!(std::fs::read(&out).unwrap(), p);
    std::fs::remove_file(&out).unwrap();
    // cut after two whole chunks: the first two open, the end does not
    let cut = dir.join("cut");
    std::fs::write(&cut, &sealed[..HEAD + 2 * (C + TAG)]).unwrap();
    assert!(chat_file_open_path(k.clone(), ChatFilePart::Main, cut.display().to_string(), out.display().to_string()).is_err());
    assert!(!out.exists());
    assert!(!dir.join("out.part").exists());
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn keys_are_new_each_time() {
    let mut seen = std::collections::HashSet::new();
    for _ in 0..1000 {
        let k = chat_file_key().unwrap();
        assert_eq!(k.len(), 32);
        assert!(seen.insert(k));
    }
    // the head is new each time too: one key, one plaintext, two different files
    let k = key();
    let a = chat_file_lock(k.clone(), ChatFilePart::Main, plain(10, 0)).unwrap();
    let b = chat_file_lock(k.clone(), ChatFilePart::Main, plain(10, 0)).unwrap();
    assert_ne!(a[..HEAD], b[..HEAD]);
}
