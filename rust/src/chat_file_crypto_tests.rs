use crate::api::chat_file_crypto::ChatFilePart::{Main, Notice, Small};
use crate::api::chat_file_crypto::*;

const CHUNK: usize = 65536;
const HEAD: usize = 19;
const TAG: usize = 16;

fn key() -> Vec<u8> {
    chat_file_key().unwrap()
}

fn bytes(n: usize) -> Vec<u8> {
    (0..n).map(|i| (i * 31 % 251) as u8).collect()
}

#[test]
fn every_size_around_a_chunk_opens_again() {
    for n in [0, 1, 15, 16, CHUNK - 1, CHUNK, CHUNK + 1, 2 * CHUNK - TAG, 2 * CHUNK, 3 * CHUNK + 7] {
        let k = key();
        let sealed = chat_file_lock(k.clone(), Main, bytes(n)).unwrap();
        assert_eq!(sealed.len(), HEAD + n + TAG * n.div_ceil(CHUNK).max(1), "{n}");
        assert_eq!(chat_file_open(k, Main, sealed).unwrap(), bytes(n), "{n}");
    }
}

#[test]
fn the_same_file_never_looks_the_same_and_shows_nothing() {
    let k = key();
    let plain = b"SECRET-MARKER-SECRET-MARKER".repeat(40);
    let a = chat_file_lock(k.clone(), Main, plain.clone()).unwrap();
    let b = chat_file_lock(k, Main, plain).unwrap();
    assert_ne!(a, b);
    assert!(!a.windows(13).any(|w| w == b"SECRET-MARKER"));
    assert_ne!(key(), key());
}

#[test]
fn another_key_or_part_does_not_open_it() {
    let k = key();
    let sealed = chat_file_lock(k.clone(), Main, bytes(100)).unwrap();
    assert!(chat_file_open(key(), Main, sealed.clone()).is_err());
    assert!(chat_file_open(k.clone(), Small, sealed.clone()).is_err());
    assert!(chat_file_open(k, Notice, sealed.clone()).is_err());
    assert!(chat_file_open(vec![0; 31], Main, sealed).is_err());
    assert!(chat_file_lock(vec![], Main, bytes(1)).is_err());
}

#[test]
fn any_changed_bit_does_not_open() {
    let k = key();
    let sealed = chat_file_lock(k.clone(), Main, bytes(40)).unwrap();
    for i in 0..sealed.len() {
        for bit in 0..8 {
            let mut bad = sealed.clone();
            bad[i] ^= 1 << bit;
            assert!(chat_file_open(k.clone(), Main, bad).is_err(), "byte {i} bit {bit}");
        }
    }
}

#[test]
fn a_cut_longer_or_reordered_file_does_not_open() {
    let k = key();
    let sealed = chat_file_lock(k.clone(), Main, bytes(3 * CHUNK + 5)).unwrap();
    let c = CHUNK + TAG;
    for cut in [0, 1, HEAD - 1, HEAD, HEAD + TAG, HEAD + c, HEAD + c + 1, HEAD + 2 * c, HEAD + 3 * c, sealed.len() - 1] {
        assert!(chat_file_open(k.clone(), Main, sealed[..cut].to_vec()).is_err(), "cut {cut}");
    }
    let mut longer = sealed.clone();
    longer.push(0);
    assert!(chat_file_open(k.clone(), Main, longer).is_err());
    let mut swapped = sealed[..HEAD].to_vec();
    swapped.extend_from_slice(&sealed[HEAD + c..HEAD + 2 * c]);
    swapped.extend_from_slice(&sealed[HEAD..HEAD + c]);
    swapped.extend_from_slice(&sealed[HEAD + 2 * c..]);
    assert!(chat_file_open(k.clone(), Main, swapped).is_err());
    // A whole last chunk dropped at a chunk border must not pass as a shorter file.
    let even = chat_file_lock(k.clone(), Main, bytes(2 * CHUNK)).unwrap();
    assert!(chat_file_open(k, Main, even[..HEAD + c].to_vec()).is_err());
}

#[test]
fn files_open_again_and_a_failure_leaves_no_file() {
    let dir = std::env::temp_dir().join(format!("sis-cf-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let p = |n: &str| dir.join(n).to_str().unwrap().to_string();
    let k = key();
    std::fs::write(p("in"), bytes(5 * CHUNK + 9)).unwrap();
    chat_file_lock_path(k.clone(), Main, p("in"), p("sealed")).unwrap();
    chat_file_open_path(k.clone(), Main, p("sealed"), p("out")).unwrap();
    assert_eq!(std::fs::read(p("out")).unwrap(), bytes(5 * CHUNK + 9));
    // Memory and file make the same format.
    assert_eq!(chat_file_open(k.clone(), Main, std::fs::read(p("sealed")).unwrap()).unwrap().len(), 5 * CHUNK + 9);

    // Damage late in the file: the opened start must not stay on the phone.
    let mut bad = std::fs::read(p("sealed")).unwrap();
    let at = bad.len() - 3;
    bad[at] ^= 1;
    std::fs::write(p("bad"), bad).unwrap();
    assert!(chat_file_open_path(k.clone(), Main, p("bad"), p("no")).is_err());
    assert!(chat_file_open_path(k, Main, p("missing"), p("no")).is_err());
    let mut left: Vec<_> = std::fs::read_dir(&dir).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
    left.sort();
    assert_eq!(left, ["bad", "in", "out", "sealed"]);
    std::fs::remove_dir_all(&dir).unwrap();
}
