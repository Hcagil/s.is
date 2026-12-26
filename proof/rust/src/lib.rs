//! The app's own files, compiled unchanged into this test crate.
#![allow(dead_code)]

pub mod c_api {
    /// The same wipe as rust/src/c_api.rs.
    pub(crate) fn wipe(buf: &mut [u8]) {
        for i in buf.iter_mut() {
            unsafe { std::ptr::write_volatile(i, 0) };
        }
        std::sync::atomic::compiler_fence(std::sync::atomic::Ordering::SeqCst);
    }
}

#[path = "../../../rust/src/api/chat_file_crypto.rs"]
pub mod chat_file_crypto;
#[path = "../../../rust/src/api/megolm.rs"]
pub mod megolm;
#[path = "../../../rust/src/api/olm.rs"]
pub mod olm;

pub mod api {
    pub use super::{chat_file_crypto, megolm, olm};
}

#[cfg(test)]
mod file_checks;
#[cfg(test)]
mod megolm_checks;
#[cfg(test)]
mod olm_checks;
