pub mod api;
mod c_api;
mod frb_generated;
mod notice;
#[cfg(test)]
mod notice_tests;
#[cfg(test)]
mod peek_group_tests;
#[cfg(test)]
mod peek_reaction_tests;
#[cfg(test)]
mod admin_view_crypto_tests;
#[cfg(test)]
mod admin_view_pad_tests;
#[cfg(test)]
mod admin_view_note_tests;
#[cfg(test)]
mod admin_file_crypto_tests;
#[cfg(test)]
mod admin_file_crypto_tamper_tests;
#[cfg(test)]
mod admin_file_crypto_path_tests;
#[cfg(test)]
mod backup_vectors_tests;
#[cfg(test)]
mod backup_row_tamper_tests;
#[cfg(test)]
mod backup_row_size_tests;
#[cfg(test)]
mod backup_keys_tests;
#[cfg(test)]
mod backup_row_limit_tests;
#[cfg(test)]
mod chat_file_crypto_tests;
#[cfg(test)]
mod megolm_tests;
