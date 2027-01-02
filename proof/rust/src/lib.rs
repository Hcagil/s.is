//! The app's own files, compiled unchanged into this test crate.
#![allow(dead_code)]

#[path = "../../../rust/src/c_api.rs"]
pub mod c_api;
#[path = "../../../rust/src/notice.rs"]
mod notice;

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
#[cfg(test)]
mod peek_checks;
