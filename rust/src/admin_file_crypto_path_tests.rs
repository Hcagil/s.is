use crate::admin_file_crypto_tests::{key, plaintext};
use crate::api::admin_file_crypto::*;
use std::future::Future;
use std::path::PathBuf;

fn block_on<F: Future>(f: F) -> F::Output {
    let mut f = Box::pin(f);
    let mut cx = std::task::Context::from_waker(std::task::Waker::noop());
    loop {
        if let std::task::Poll::Ready(v) = f.as_mut().poll(&mut cx) {
            return v;
        }
    }
}
fn tmp(name: &str) -> PathBuf {
    let mut p = std::env::temp_dir();
    p.push(format!("sisaf_{}_{}", std::process::id(), name));
    let _ = std::fs::remove_file(&p);
    p
}
fn s(p: &PathBuf) -> String {
    p.to_string_lossy().into_owned()
}

#[test]
fn roundtrip_and_failures_leave_no_dst() {
    // Setup source file
    let src = tmp("a_src");
    std::fs::write(&src, plaintext(70000)).unwrap();

    // Encrypt
    let enc = tmp("a_enc");
    let sealed = block_on(admin_file_encrypt(
        s(&src),
        s(&enc),
        key(),
        1,
    ))
    .unwrap();
    assert_eq!(sealed.csize, 70032);
    assert_eq!(std::fs::metadata(&enc).unwrap().len(), 70032);

    // Decrypt
    let out = tmp("a_out");
    let n = block_on(admin_file_decrypt(
        s(&enc),
        s(&out),
        key(),
        1,
        sealed.csize,
        sealed.digest.clone(),
    ))
    .unwrap();
    assert_eq!(n, 70000);
    assert_eq!(std::fs::read(&out).unwrap(), plaintext(70000));

    // Failure cases
    // (a) wrong digest
    let mut bad_digest = sealed.digest.clone();
    let first_char = bad_digest.chars().next().unwrap();
    let new_char = if first_char == '0' { '1' } else { '0' };
    bad_digest.replace_range(0..1, &new_char.to_string());
    let dst_a = tmp("a_bad1");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&dst_a),
        key(),
        1,
        sealed.csize,
        bad_digest
    ))
    .is_err());
    assert!(!dst_a.exists());

    // (b) csize + 1
    let dst_b = tmp("a_bad2");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&dst_b),
        key(),
        1,
        sealed.csize + 1,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!dst_b.exists());

    // (c) csize - 1
    let dst_c = tmp("a_bad3");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&dst_c),
        key(),
        1,
        sealed.csize - 1,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!dst_c.exists());

    // (d) wrong dir
    let dst_d = tmp("a_bad4");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&dst_d),
        key(),
        2,
        sealed.csize,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!dst_d.exists());

    // (e) wrong key
    let mut wrong_key = key();
    wrong_key[0] ^= 1;
    let dst_e = tmp("a_bad5");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&dst_e),
        wrong_key,
        1,
        sealed.csize,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!dst_e.exists());

    // (f) src missing
    let missing_src = tmp("a_missing");
    let dst_f = tmp("a_bad6");
    assert!(block_on(admin_file_decrypt(
        s(&missing_src),
        s(&dst_f),
        key(),
        1,
        sealed.csize,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!dst_f.exists());

    // Clean up
    let _ = std::fs::remove_file(&src);
    let _ = std::fs::remove_file(&enc);
    let _ = std::fs::remove_file(&out);
}

#[test]
fn digest_checked_before_decrypt_ignores_content() {
    // Encrypt small file
    let src = tmp("b_src");
    std::fs::write(&src, plaintext(10)).unwrap();
    let enc = tmp("b_enc");
    let sealed = block_on(admin_file_encrypt(
        s(&src),
        s(&enc),
        key(),
        1,
    ))
    .unwrap();

    // Flip last byte of encrypted file
    let mut data = std::fs::read(&enc).unwrap();
    let last = data.len() - 1;
    data[last] ^= 0xFF;
    std::fs::write(&enc, &data).unwrap();

    // Attempt decrypt with original digest
    let out = tmp("b_out");
    assert!(block_on(admin_file_decrypt(
        s(&enc),
        s(&out),
        key(),
        1,
        sealed.csize,
        sealed.digest.clone()
    ))
    .is_err());
    assert!(!out.exists());

    // Clean up
    let _ = std::fs::remove_file(&src);
    let _ = std::fs::remove_file(&enc);
}

#[test]
fn encrypt_failures_leave_no_dst() {
    // src missing
    let missing_src = tmp("c_missing");
    let dst1 = tmp("c_dst1");
    assert!(block_on(admin_file_encrypt(
        s(&missing_src),
        s(&dst1),
        key(),
        1
    ))
    .is_err());
    assert!(!dst1.exists());

    // dir 7 with existing src
    let src = tmp("c_src");
    std::fs::write(&src, plaintext(100)).unwrap();
    let dst2 = tmp("c_dst2");
    assert!(block_on(admin_file_encrypt(
        s(&src),
        s(&dst2),
        key(),
        7
    ))
    .is_err());
    assert!(!dst2.exists());

    // key of 31 bytes
    let mut bad_key = key();
    bad_key.pop();
    let dst3 = tmp("c_dst3");
    assert!(block_on(admin_file_encrypt(
        s(&src),
        s(&dst3),
        bad_key,
        1
    ))
    .is_err());
    assert!(!dst3.exists());

    // Clean up
    let _ = std::fs::remove_file(&src);
}
