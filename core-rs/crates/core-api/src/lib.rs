//! Rust facade shared by the CLI and the versioned C-FFI bridge.
#![deny(unsafe_code)]
pub use catalog_db as catalog;
pub use p2p_proxy as streaming;
pub use plugin_client as sources;

mod engine;
pub mod ffi;
pub mod remote;

pub use engine::{ABI_VERSION, CoreEngine};
pub use remote::RemoteServer;
#[cfg(feature = "watch-party")]
pub use watch_party;
