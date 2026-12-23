//! mailcore: the Ubuntu Touch port of "You've got Mail" without its screens. `engine` is the app; `ffi`
//! hands it to the Qt shell in `../cpp` as JSON over a C ABI. Nothing in here logs.

pub mod client;
pub mod compose;
pub mod db;
pub mod engine;
pub mod envelope;
pub mod error;
pub mod ffi;
pub mod html;
pub mod imap;
pub mod mime;
pub mod net;
pub mod otp;
pub mod providers;
mod providers_table;
pub mod secrets;
pub mod smtp;
pub mod store;
pub mod structure;
pub mod tls;
