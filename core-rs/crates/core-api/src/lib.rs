//! Rust facade shared by the CLI and the versioned C-FFI bridge.
#![deny(unsafe_code)]
pub use catalog_db as catalog;
pub use p2p_proxy as streaming;
pub use plugin_client as sources;

mod engine;
pub mod ffi;
pub mod remote;

#[cfg(target_os = "android")]
mod android {
    use jni::{EnvUnowned, errors::ThrowRuntimeExAndDefault, jni_mangle, objects::JObject};

    // Called with applicationContext before Dart opens the first core handle.
    #[allow(non_snake_case)]
    #[jni_mangle("org.zonan.zonan.MainActivity")]
    pub fn initTls<'local>(
        mut env: EnvUnowned<'local>,
        _activity: JObject<'local>,
        application: JObject<'local>,
    ) {
        env.with_env(|env| rustls_platform_verifier::android::init_with_env(env, application))
            .resolve::<ThrowRuntimeExAndDefault>();
    }
}

pub use engine::{ABI_VERSION, CoreEngine};
pub use remote::RemoteServer;
#[cfg(feature = "watch-party")]
pub use watch_party;
