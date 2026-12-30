//! Offline link and runtime probes. No server, peer discovery or filesystem writes.

use std::error::Error;

#[test]
fn rqbit_accepts_an_offline_magnet() -> Result<(), Box<dyn Error>> {
    let magnet =
        librqbit::Magnet::parse("magnet:?xt=urn:btih:0000000000000000000000000000000000000000")?;
    assert!(magnet.as_id20().is_some());
    assert!(magnet.trackers.is_empty());
    // Require the linker to resolve the session implementation without polling it.
    drop(std::hint::black_box(librqbit::Session::new(".".into())));
    Ok(())
}

#[tokio::test]
async fn rustls_client_builds_without_network() -> Result<(), reqwest::Error> {
    let client = reqwest::Client::builder()
        .use_rustls_tls()
        .no_proxy()
        .build()?;
    let request = client.get("https://example.invalid/").build()?;
    assert_eq!(request.url().scheme(), "https");
    Ok(())
}

#[test]
fn bundled_sqlite_runs_in_memory() -> rusqlite::Result<()> {
    let db = rusqlite::Connection::open_in_memory()?;
    let value: i64 = db.query_row("SELECT ?1", [i64::MAX], |row| row.get(0))?;
    assert_eq!(value, i64::MAX);
    Ok(())
}
