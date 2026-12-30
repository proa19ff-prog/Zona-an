//! Versioned C ABI for `dart:ffi`, iOS static linking, and future tvOS hosts.
//! All memory allocated by Rust must be freed with `zonan_core_string_free`.
#![allow(unsafe_code)]

use crate::engine::{ABI_VERSION, CoreEngine};
use std::{
    ffi::{CStr, CString, c_char},
    path::Path,
    ptr,
};

pub struct ZonanCore(CoreEngine);

const OK: i32 = 0;
const ERR_INVALID_ARG: i32 = 1;
const ERR_RUNTIME: i32 = 2;

fn to_c_string(text: &str) -> *mut c_char {
    // Strip interior NULs so error/response reporting never panics.
    match CString::new(text) {
        Ok(c) => c.into_raw(),
        Err(_) => {
            let sanitized = text.replace('\0', " ");
            CString::new(sanitized)
                .map(CString::into_raw)
                .unwrap_or(ptr::null_mut())
        }
    }
}

/// Write an error message into `out_err` if provided.
///
/// # Safety
/// `out_err` must be null or point to writable memory for a single `*mut c_char`.
unsafe fn write_err(out_err: *mut *mut c_char, msg: &str) {
    if !out_err.is_null() {
        unsafe { *out_err = to_c_string(msg) };
    }
}

/// Clear an output pointer if non-null.
///
/// # Safety
/// `out` must be null or point to writable memory for a single `*mut T`.
unsafe fn clear_out<T>(out: *mut *mut T) {
    if !out.is_null() {
        unsafe { *out = ptr::null_mut() };
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn zonan_core_abi_version() -> u32 {
    ABI_VERSION
}

/// Create a new core engine instance.
///
/// # Safety
/// - `data_dir_utf8` must be null or a valid NUL-terminated UTF-8 C string.
/// - `out_handle` must be a valid writable pointer.
/// - `out_err` must be null or a valid writable pointer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zonan_core_create(
    data_dir_utf8: *const c_char,
    portable: u8,
    out_handle: *mut *mut ZonanCore,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe {
        clear_out(out_handle);
        clear_out(out_err);
    }
    if out_handle.is_null() {
        unsafe { write_err(out_err, "out_handle is null") };
        return ERR_INVALID_ARG;
    }
    let dir = if data_dir_utf8.is_null() {
        None
    } else {
        let Ok(s) = unsafe { CStr::from_ptr(data_dir_utf8) }.to_str() else {
            unsafe { write_err(out_err, "data_dir_utf8 is not valid UTF-8") };
            return ERR_INVALID_ARG;
        };
        if s.is_empty() {
            None
        } else {
            Some(Path::new(s))
        }
    };
    match CoreEngine::open(dir, portable != 0) {
        Ok(engine) => {
            unsafe { *out_handle = Box::into_raw(Box::new(ZonanCore(engine))) };
            OK
        }
        Err(err) => {
            unsafe { write_err(out_err, &format!("{err:#}")) };
            ERR_RUNTIME
        }
    }
}

/// Destroy a core engine instance, stopping any active proxy session and runtime cleanly.
///
/// # Safety
/// `handle` must be null or a pointer previously returned by `zonan_core_create` and not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zonan_core_destroy(handle: *mut ZonanCore) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// Execute a JSON command against the core engine.
///
/// # Safety
/// - `handle` must be a valid pointer returned by `zonan_core_create`.
/// - `command_json` must be a valid NUL-terminated UTF-8 C string.
/// - `out_json` must be a valid writable pointer.
/// - `out_err` must be null or a valid writable pointer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zonan_core_call_json(
    handle: *mut ZonanCore,
    command_json: *const c_char,
    out_json: *mut *mut c_char,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe {
        clear_out(out_json);
        clear_out(out_err);
    }
    if handle.is_null() || command_json.is_null() || out_json.is_null() {
        unsafe { write_err(out_err, "null pointer argument") };
        return ERR_INVALID_ARG;
    }
    let Ok(cmd) = unsafe { CStr::from_ptr(command_json) }.to_str() else {
        unsafe { write_err(out_err, "command_json is not valid UTF-8") };
        return ERR_INVALID_ARG;
    };
    let core = unsafe { &*handle };
    match core.0.call_json(cmd) {
        Ok(json) => {
            unsafe { *out_json = to_c_string(&json) };
            OK
        }
        Err(err) => {
            unsafe { write_err(out_err, &format!("{err:#}")) };
            ERR_RUNTIME
        }
    }
}

/// Free a C string returned by `zonan_core_create` or `zonan_core_call_json`.
///
/// # Safety
/// `ptr` must be null or a pointer previously allocated by this library and not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zonan_core_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(unsafe { CString::from_raw(ptr) });
    }
}
