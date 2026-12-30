use anyhow::Result;
use core_api::{
    ABI_VERSION, CoreEngine,
    ffi::{
        ZonanCore, zonan_core_abi_version, zonan_core_call_json, zonan_core_create,
        zonan_core_destroy, zonan_core_string_free,
    },
};
use serde_json::{Value, json};
use std::{
    ffi::{CStr, CString},
    fs, ptr,
    time::Duration,
};
use tempfile::tempdir;

#[test]
fn engine_catalog_progress_track_prefs_and_local_proxy() -> Result<()> {
    let tmp = tempdir()?;
    let media_dir = tmp.path().join("media");
    fs::create_dir_all(&media_dir)?;
    let sample = b"0123456789abcdef_zonan_stage2_test_payload";
    fs::write(media_dir.join("Example.S01E03.1080p.mkv"), sample)?;

    let engine = CoreEngine::open(Some(&tmp.path().join("db")), false)?;
    let ping: Value = serde_json::from_str(&engine.call_json(r#"{"op":"ping"}"#)?)?;
    assert_eq!(ping["abi_version"], ABI_VERSION);
    assert_eq!(ping["active_session"], false);

    let sources: Value = serde_json::from_str(&engine.call_json(r#"{"op":"list_sources"}"#)?)?;
    assert_eq!(sources.as_array().map(Vec::len), Some(2));

    let demo: Value = serde_json::from_str(
        &engine.call_json(r#"{"op":"catalog","source":"open-demo","kind":"movie"}"#)?,
    )?;
    assert_eq!(demo.as_array().map(Vec::len), Some(2));

    let scan: Value = serde_json::from_str(
        &engine.call_json(&json!({"op":"scan","path": media_dir}).to_string())?,
    )?;
    assert_eq!(scan["indexed"], 1);

    let series: Value = serde_json::from_str(
        &engine.call_json(r#"{"op":"catalog","source":"local-library","kind":"series"}"#)?,
    )?;
    assert_eq!(series.as_array().map(Vec::len), Some(1));
    let id: i64 = series[0]["id"].as_str().unwrap_or("0").parse()?;
    assert!(id > 0);

    engine.call_json(
        &json!({
            "op":"save_progress",
            "source":"local-library",
            "id": id.to_string(),
            "position_ms": 12345,
            "duration_ms": 60000
        })
        .to_string(),
    )?;
    let progress: Value = serde_json::from_str(&engine.call_json(
        &json!({"op":"get_progress","source":"local-library","id":id.to_string()}).to_string(),
    )?)?;
    assert_eq!(progress["position_ms"], 12345);

    engine.call_json(
        &json!({
            "op":"save_track_pref",
            "scope_key":"series:example",
            "audio_lang":"ru",
            "audio_studio":"LostFilm",
            "subtitle_lang":"en",
            "subtitle_off":false
        })
        .to_string(),
    )?;
    let pref: Value = serde_json::from_str(
        &engine.call_json(r#"{"op":"get_track_pref","scope_key":"series:example"}"#)?,
    )?;
    assert_eq!(pref["audio_lang"], "ru");
    assert_eq!(pref["audio_studio"], "LostFilm");

    let session: Value = serde_json::from_str(
        &engine.call_json(&json!({"op":"open_session","kind":"local","id":id}).to_string())?,
    )?;
    let url = session["url"].as_str().unwrap_or_default().to_owned();
    assert!(url.starts_with("http://127.0.0.1:"));

    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()?;
    let bytes = rt.block_on(async {
        let client = reqwest::Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(10))
            .build()?;
        let head = client.head(&url).send().await?;
        anyhow::ensure!(head.status() == 200, "HEAD failed");
        let resp = client
            .get(&url)
            .header("Range", "bytes=0-15")
            .send()
            .await?;
        anyhow::ensure!(resp.status() == 206, "GET 206 failed");
        Ok::<_, anyhow::Error>(resp.bytes().await?)
    })?;
    assert_eq!(&bytes[..], &sample[..16]);

    let status: Value = serde_json::from_str(&engine.call_json(r#"{"op":"session_status"}"#)?)?;
    assert_eq!(status["active"], true);

    engine.call_json(r#"{"op":"stop_session"}"#)?;
    let status_after: Value =
        serde_json::from_str(&engine.call_json(r#"{"op":"session_status"}"#)?)?;
    assert_eq!(status_after["active"], false);

    // Confirm listener is closed.
    let closed = rt.block_on(async {
        let client = reqwest::Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(2))
            .build()?;
        Ok::<_, anyhow::Error>(client.head(&url).send().await.is_err())
    })?;
    assert!(closed);
    Ok(())
}

#[test]
fn c_ffi_roundtrip_and_error_guards() -> Result<()> {
    assert_eq!(zonan_core_abi_version(), ABI_VERSION);
    let tmp = tempdir()?;
    let dir_c = CString::new(tmp.path().to_string_lossy().as_ref())?;
    let mut handle: *mut ZonanCore = ptr::null_mut();
    let mut err: *mut std::ffi::c_char = ptr::null_mut();

    // Null output handle is rejected safely.
    assert_eq!(
        unsafe { zonan_core_create(dir_c.as_ptr(), 0, ptr::null_mut(), &mut err) },
        1
    );
    assert!(!err.is_null());
    unsafe { zonan_core_string_free(err) };
    err = ptr::null_mut();

    // Create instance.
    assert_eq!(
        unsafe { zonan_core_create(dir_c.as_ptr(), 0, &mut handle, &mut err) },
        0
    );
    assert!(!handle.is_null());
    assert!(err.is_null());

    // Valid ping call.
    let cmd = CString::new(r#"{"op":"ping"}"#)?;
    let mut out: *mut std::ffi::c_char = ptr::null_mut();
    assert_eq!(
        unsafe { zonan_core_call_json(handle, cmd.as_ptr(), &mut out, &mut err) },
        0
    );
    assert!(!out.is_null());
    let json_text = unsafe { CStr::from_ptr(out) }.to_str()?.to_owned();
    unsafe { zonan_core_string_free(out) };
    let parsed: Value = serde_json::from_str(&json_text)?;
    assert_eq!(parsed["abi_version"], ABI_VERSION);

    // Invalid command returns error code without crashing.
    let bad = CString::new(r#"{"op":"nope"}"#)?;
    out = ptr::null_mut();
    assert_eq!(
        unsafe { zonan_core_call_json(handle, bad.as_ptr(), &mut out, &mut err) },
        2
    );
    assert!(out.is_null());
    assert!(!err.is_null());
    unsafe { zonan_core_string_free(err) };

    unsafe { zonan_core_destroy(handle) };
    unsafe { zonan_core_destroy(ptr::null_mut()) };
    Ok(())
}
