//! Safe, runtime-owning engine facade shared by CLI tests and the C-FFI layer.
#![forbid(unsafe_code)]

use crate::{
    catalog::{BackupSnapshot, Catalog, Shelf, TrackPref, data_dir},
    remote::RemoteServer,
    sources::{Kind, Library, Request, Source, WebDavClient, builtins},
    streaming::{HttpWindow, LocalFile, MAX_META, Proxy, StreamBackend, Torrent, TorrentOptions},
};
use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    net::IpAddr,
    num::NonZeroU32,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{io::AsyncReadExt, runtime::Runtime};
use uuid::Uuid;

pub const ABI_VERSION: u32 = 1;
const TMDB_TTL_SECS: i64 = 24 * 3600;
const BACKUP_FILE: &str = "zonan-backup.json";

struct ActiveSession {
    id: String,
    proxy: Proxy,
    size_bytes: u64,
    mime: &'static str,
}

pub struct CoreEngine {
    runtime: Runtime,
    data_path: PathBuf,
    portable: bool,
    library: Library,
    sources: BTreeMap<&'static str, Arc<dyn Source>>,
    session: Mutex<Option<ActiveSession>>,
    remote: Mutex<Option<RemoteServer>>,
    #[cfg(feature = "watch-party")]
    party: Mutex<Option<watch_party::WatchPartyServer>>,
}

impl CoreEngine {
    pub fn open(data_dir_override: Option<&Path>, portable: bool) -> Result<Self> {
        let exe = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("."));
        let fallback = data_dir_override
            .map(Path::to_path_buf)
            .unwrap_or_else(|| PathBuf::from("data"));
        let is_portable = portable
            || exe
                .parent()
                .is_some_and(|p| p.join("portable.flag").is_file());
        let resolved = if portable {
            data_dir(&exe, true, &fallback)?
        } else if let Some(explicit) = data_dir_override {
            explicit.to_path_buf()
        } else {
            data_dir(&exe, false, &fallback)?
        };
        let catalog = Catalog::open(&resolved)?;
        let library = Library::new(catalog);
        let sources = builtins(library.clone());
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("zonan-core")
            .enable_all()
            .build()?;
        Ok(Self {
            runtime,
            data_path: resolved,
            portable: is_portable,
            library,
            sources,
            session: Mutex::new(None),
            remote: Mutex::new(None),
            #[cfg(feature = "watch-party")]
            party: Mutex::new(None),
        })
    }

    pub fn data_dir(&self) -> &Path {
        &self.data_path
    }

    pub fn call_json(&self, raw_command: &str) -> Result<String> {
        ensure!(
            !raw_command.is_empty() && raw_command.len() <= 256 * 1024,
            "invalid command size"
        );
        let cmd: Value = serde_json::from_str(raw_command).context("invalid command JSON")?;
        let response = self.dispatch(&cmd)?;
        Ok(serde_json::to_string(&response)?)
    }

    pub fn stop_active_session(&self) -> Result<()> {
        let old = self
            .session
            .lock()
            .map_err(|_| anyhow::anyhow!("session lock poisoned"))?
            .take();
        if let Some(active) = old {
            self.runtime.block_on(active.proxy.shutdown())?;
        }
        Ok(())
    }

    fn dispatch(&self, cmd: &Value) -> Result<Value> {
        let op = cmd["op"].as_str().context("missing string field 'op'")?;
        match op {
            "ping" => {
                let active = self
                    .session
                    .lock()
                    .map_err(|_| anyhow::anyhow!("session lock poisoned"))?
                    .is_some();
                Ok(json!({
                    "abi_version": ABI_VERSION,
                    "data_dir": self.data_path.to_string_lossy(),
                    "portable": self.portable,
                    "active_session": active,
                    "watch_party_supported": cfg!(feature = "watch-party"),
                }))
            }
            "list_sources" => {
                let mut out = Vec::new();
                for source in self.sources.values() {
                    let s = source.clone();
                    let manifest = self.runtime.block_on(s.request(Request::Manifest))?;
                    out.push(manifest);
                }
                Ok(Value::Array(out))
            }
            "catalog" => {
                let source = self.source_by_name(req_str(cmd, "source")?)?;
                let kind = parse_kind(req_str(cmd, "kind")?)?;
                let search = cmd["search"].as_str().unwrap_or("").to_owned();
                let genre = cmd["genre"].as_str().unwrap_or("").to_owned();
                let page = u32::try_from(cmd["page"].as_u64().unwrap_or(1))
                    .context("invalid page number")?;
                self.runtime.block_on(source.request(Request::Catalog {
                    kind,
                    search,
                    genre,
                    page,
                }))
            }
            "meta" => {
                let source = self.source_by_name(req_str(cmd, "source")?)?;
                let kind = parse_kind(req_str(cmd, "kind")?)?;
                let id = req_str(cmd, "id")?.to_owned();
                self.runtime
                    .block_on(source.request(Request::Meta(kind, id)))
            }
            "streams" => {
                let source = self.source_by_name(req_str(cmd, "source")?)?;
                let kind = parse_kind(req_str(cmd, "kind")?)?;
                let id = req_str(cmd, "id")?.to_owned();
                self.runtime
                    .block_on(source.request(Request::Streams(kind, id)))
            }
            "subtitles" => {
                let source = self.source_by_name(req_str(cmd, "source")?)?;
                let kind = parse_kind(req_str(cmd, "kind")?)?;
                let id = req_str(cmd, "id")?.to_owned();
                self.runtime
                    .block_on(source.request(Request::Subtitles(kind, id)))
            }
            "scan" => {
                let path = req_str(cmd, "path")?;
                let indexed = self.runtime.block_on(self.library.scan(Path::new(path)))?;
                Ok(json!({ "indexed": indexed }))
            }
            "save_progress" => {
                let source = req_str(cmd, "source")?.to_owned();
                let id = req_str(cmd, "id")?.to_owned();
                let position_ms = cmd["position_ms"]
                    .as_i64()
                    .context("missing integer field 'position_ms'")?;
                let duration_ms = match cmd.get("duration_ms") {
                    Some(Value::Null) | None => None,
                    Some(v) => Some(v.as_i64().context("invalid duration_ms")?),
                };
                let key = id.clone();
                let src = source.clone();
                let progress = self.runtime.block_on(self.library.run(move |db| {
                    db.save_position(&src, &key, position_ms, duration_ms)?;
                    db.progress(&src, &key)
                }))?;
                Ok(json!(progress))
            }
            "get_progress" => {
                let source = req_str(cmd, "source")?.to_owned();
                let id = req_str(cmd, "id")?.to_owned();
                let progress = self
                    .runtime
                    .block_on(self.library.run(move |db| db.progress(&source, &id)))?;
                Ok(json!(progress))
            }
            "set_bookmark" => {
                let source = req_str(cmd, "source")?.to_owned();
                let id = req_str(cmd, "id")?.to_owned();
                let bookmarked = cmd["bookmarked"]
                    .as_bool()
                    .context("missing bool field 'bookmarked'")?;
                let key = id.clone();
                let src = source.clone();
                let progress = self.runtime.block_on(self.library.run(move |db| {
                    db.bookmark(&src, &key, bookmarked)?;
                    db.progress(&src, &key)
                }))?;
                Ok(json!(progress))
            }
            "shelf" => {
                let shelf = match req_str(cmd, "shelf")? {
                    "history" => Shelf::History,
                    "continue" => Shelf::Continue,
                    "bookmarks" => Shelf::Bookmarks,
                    other => bail!("unknown shelf '{other}'"),
                };
                let page = u32::try_from(cmd["page"].as_u64().unwrap_or(1))
                    .context("invalid page number")?;
                let items = self
                    .runtime
                    .block_on(self.library.run(move |db| db.shelf(shelf, page)))?;
                Ok(json!(items))
            }
            "save_track_pref" => {
                let pref = TrackPref {
                    scope_key: req_str(cmd, "scope_key")?.to_owned(),
                    audio_lang: opt_str(cmd, "audio_lang")?,
                    audio_studio: opt_str(cmd, "audio_studio")?,
                    subtitle_lang: opt_str(cmd, "subtitle_lang")?,
                    subtitle_off: cmd["subtitle_off"].as_bool().unwrap_or(false),
                };
                let saved = pref.clone();
                self.runtime
                    .block_on(self.library.run(move |db| db.save_track_pref(&saved)))?;
                Ok(json!(pref))
            }
            "get_track_pref" => {
                let scope = req_str(cmd, "scope_key")?.to_owned();
                let pref = self
                    .runtime
                    .block_on(self.library.run(move |db| db.track_pref(&scope)))?;
                Ok(json!(pref))
            }
            "open_session" => self.open_session(cmd),
            "stop_session" => {
                let expected = cmd["session_id"].as_str();
                if let Some(id) = expected {
                    let matches = self
                        .session
                        .lock()
                        .map_err(|_| anyhow::anyhow!("session lock poisoned"))?
                        .as_ref()
                        .is_some_and(|s| s.id == id);
                    if !matches {
                        return Ok(json!({ "stopped": false }));
                    }
                }
                self.stop_active_session()?;
                Ok(json!({ "stopped": true }))
            }
            "session_status" => {
                let guard = self
                    .session
                    .lock()
                    .map_err(|_| anyhow::anyhow!("session lock poisoned"))?;
                if let Some(s) = guard.as_ref() {
                    Ok(json!({
                        "active": true,
                        "session_id": s.id,
                        "size_bytes": s.size_bytes,
                        "mime": s.mime,
                    }))
                } else {
                    Ok(json!({ "active": false }))
                }
            }
            "get_setting" => {
                let key = req_str(cmd, "key")?.to_owned();
                let value = self
                    .runtime
                    .block_on(self.library.run(move |db| db.setting(&key)))?;
                Ok(json!({ "value": value }))
            }
            "set_setting" => {
                let key = req_str(cmd, "key")?.to_owned();
                let value = req_str(cmd, "value")?.to_owned();
                self.runtime
                    .block_on(self.library.run(move |db| db.set_setting(&key, &value)))?;
                Ok(json!({ "saved": true }))
            }
            "library_roots" => {
                let roots = self
                    .runtime
                    .block_on(self.library.run(|db| db.library_roots()))?;
                Ok(json!(roots))
            }
            "add_library_root" => {
                let path = PathBuf::from(req_str(cmd, "path")?);
                let scan_path = path.clone();
                let saved = self
                    .runtime
                    .block_on(self.library.run(move |db| db.add_library_root(&path)))?;
                let indexed = self.runtime.block_on(self.library.scan(&scan_path))?;
                Ok(json!({ "path": saved, "indexed": indexed }))
            }
            "remove_library_root" => {
                let path = req_str(cmd, "path")?.to_owned();
                self.runtime
                    .block_on(self.library.run(move |db| db.remove_library_root(&path)))?;
                Ok(json!({ "removed": true }))
            }
            "clear_cache" => {
                let cache_dir = self.data_path.join("cache");
                let poster_dir = self.data_path.join("posters");
                let mut removed = 0u64;
                for dir in [cache_dir, poster_dir] {
                    if dir.is_dir() {
                        removed += clear_dir_files(&dir);
                    }
                }
                Ok(json!({ "removed_files": removed }))
            }
            "tmdb_search" => self.tmdb_search(cmd),
            "webdav_list" => self.webdav_list(cmd),
            "webdav_backup" => self.webdav_backup(cmd),
            "webdav_restore" => self.webdav_restore(cmd),
            "remote_start" => self.remote_start(cmd),
            "remote_stop" => self.remote_stop(),
            "remote_status" => self.remote_status(),
            "remote_poll" => self.remote_poll(cmd),
            #[cfg(feature = "watch-party")]
            "party_start" => self.party_start(cmd),
            #[cfg(feature = "watch-party")]
            "party_stop" => self.party_stop(),
            #[cfg(feature = "watch-party")]
            "party_status" => self.party_status(),
            other => bail!("unknown op '{other}'"),
        }
    }

    fn open_session(&self, cmd: &Value) -> Result<Value> {
        let kind = req_str(cmd, "kind")?;
        let backend: Arc<dyn StreamBackend> = match kind {
            "local" => {
                let id = cmd["id"]
                    .as_i64()
                    .context("missing integer field 'id' for local session")?;
                let video = self
                    .runtime
                    .block_on(self.library.run(move |db| db.video(id)))?;
                let file = self
                    .runtime
                    .block_on(self.library.open(&format!("local:{id}")))?;
                Arc::new(LocalFile::new(file, &video.extension)?)
            }
            "http_window" => {
                let url = req_str(cmd, "source")?;
                let byte_offset = cmd["byte_offset"]
                    .as_u64()
                    .context("missing integer field 'byte_offset'")?;
                let size_bytes = cmd["size_bytes"]
                    .as_u64()
                    .context("missing integer field 'size_bytes'")?;
                let extension = req_str(cmd, "extension")?;
                Arc::new(HttpWindow::new(url, byte_offset, size_bytes, extension)?)
            }
            "torrent" => {
                let torrent_path = req_str(cmd, "torrent_path")?;
                let file_index = usize::try_from(
                    cmd["file_index"]
                        .as_u64()
                        .context("missing integer field 'file_index'")?,
                )
                .context("invalid file_index")?;
                let use_trackers = cmd["use_trackers"].as_bool().unwrap_or(false);
                ensure!(
                    use_trackers,
                    "explicit use_trackers=true is required for external torrent sessions"
                );
                let cache_dir = self.data_path.join("cache");
                let mut opts = TorrentOptions::potato(&cache_dir);
                opts.use_trackers = true;
                if let Some(peers) = cmd["max_peers"].as_u64() {
                    opts.max_peers = usize::try_from(peers).context("invalid max_peers")?;
                }
                if let Some(cache) = cmd["cache_bytes"].as_u64() {
                    opts.cache_bytes = cache;
                }
                if let Some(bps) = cmd["download_bps"].as_u64() {
                    let v = u32::try_from(bps).context("invalid download_bps")?;
                    opts.download_bps = NonZeroU32::new(v);
                }
                let path = PathBuf::from(torrent_path);
                let torrent = self.runtime.block_on(async move {
                    let mut meta = Vec::new();
                    tokio::fs::File::open(path)
                        .await?
                        .take(MAX_META as u64 + 1)
                        .read_to_end(&mut meta)
                        .await?;
                    Torrent::from_bytes(meta, file_index, opts).await
                })?;
                Arc::new(torrent)
            }
            other => bail!("unsupported session kind '{other}'"),
        };

        // Ensure only one loopback playback session runs at a time.
        self.stop_active_session()?;

        let size_bytes = backend.size();
        let mime = backend.mime();
        let proxy = self.runtime.block_on(Proxy::start(backend))?;
        let url = proxy.url();
        let session_id = Uuid::new_v4().simple().to_string();
        let mut guard = self
            .session
            .lock()
            .map_err(|_| anyhow::anyhow!("session lock poisoned"))?;
        *guard = Some(ActiveSession {
            id: session_id.clone(),
            proxy,
            size_bytes,
            mime,
        });
        Ok(json!({
            "session_id": session_id,
            "url": url,
            "size_bytes": size_bytes,
            "mime": mime,
        }))
    }

    fn source_by_name(&self, name: &str) -> Result<Arc<dyn Source>> {
        self.sources
            .get(name)
            .cloned()
            .with_context(|| format!("unknown source '{name}'"))
    }

    fn tmdb_search(&self, cmd: &Value) -> Result<Value> {
        let query = req_str(cmd, "query")?.trim();
        ensure!(
            !query.is_empty() && query.len() <= 200,
            "invalid TMDB search query"
        );
        let kind = match cmd["kind"].as_str().unwrap_or("movie") {
            "tv" | "series" => "tv",
            _ => "movie",
        };
        let lang = cmd["language"].as_str().unwrap_or("ru-RU");
        let cache_key = format!("search:{kind}:{lang}:{}", query.to_lowercase());
        let lookup_key = cache_key.clone();
        if let Some(cached) = self.runtime.block_on(
            self.library
                .run(move |db| db.cached_tmdb(&lookup_key, TMDB_TTL_SECS)),
        )? {
            let parsed: Value = serde_json::from_str(&cached)?;
            return Ok(parsed);
        }
        let api_key = self
            .runtime
            .block_on(self.library.run(|db| db.setting("tmdb_api_key")))?
            .filter(|k| !k.trim().is_empty())
            .context("TMDB API key is not configured in settings")?;
        let url = reqwest::Url::parse_with_params(
            &format!("https://api.themoviedb.org/3/search/{kind}"),
            &[
                ("api_key", api_key.trim()),
                ("query", query),
                ("language", lang),
            ],
        )?;
        let body: Value = self.runtime.block_on(async move {
            let client = reqwest::Client::builder()
                .connect_timeout(Duration::from_secs(8))
                .timeout(Duration::from_secs(12))
                .redirect(reqwest::redirect::Policy::none())
                .build()?;
            let resp = client
                .get(url)
                .send()
                .await
                .map_err(reqwest::Error::without_url)?;
            ensure!(
                resp.status().is_success(),
                "TMDB returned HTTP {}",
                resp.status()
            );
            Ok(resp
                .json::<Value>()
                .await
                .map_err(reqwest::Error::without_url)?)
        })?;
        let serialized = serde_json::to_string(&body)?;
        if serialized.len() <= 256 * 1024 {
            let _ = self.runtime.block_on(
                self.library
                    .run(move |db| db.cache_tmdb(&cache_key, &serialized)),
            );
        }
        Ok(body)
    }

    fn webdav_client(&self, cmd: &Value) -> Result<WebDavClient> {
        let url = req_str(cmd, "url")?;
        let username = opt_str(cmd, "username")?;
        let password = opt_str(cmd, "password")?;
        WebDavClient::new(url, username, password, Duration::from_secs(12))
    }

    fn webdav_list(&self, cmd: &Value) -> Result<Value> {
        let client = self.webdav_client(cmd)?;
        let entries = self.runtime.block_on(client.list())?;
        Ok(json!(entries))
    }

    fn webdav_backup(&self, cmd: &Value) -> Result<Value> {
        let client = self.webdav_client(cmd)?;
        let filename = cmd["filename"].as_str().unwrap_or(BACKUP_FILE);
        let snapshot = self
            .runtime
            .block_on(self.library.run(|db| db.export_backup()))?;
        let bytes = serde_json::to_vec(&snapshot)?;
        self.runtime
            .block_on(client.upload_backup(filename, bytes))?;
        Ok(json!({
            "uploaded": true,
            "playback_items": snapshot.playback.len(),
            "track_prefs": snapshot.track_prefs.len(),
        }))
    }

    fn webdav_restore(&self, cmd: &Value) -> Result<Value> {
        let client = self.webdav_client(cmd)?;
        let filename = cmd["filename"].as_str().unwrap_or(BACKUP_FILE);
        let raw = self.runtime.block_on(client.download_backup(filename))?;
        let snapshot: BackupSnapshot = serde_json::from_str(&raw)?;
        let imported = self
            .runtime
            .block_on(self.library.run(move |db| db.import_backup(&snapshot)))?;
        Ok(json!({ "restored": true, "imported": imported }))
    }

    fn remote_start(&self, cmd: &Value) -> Result<Value> {
        let pin = cmd["pin"]
            .as_str()
            .map(ToOwned::to_owned)
            .unwrap_or_else(|| format!("{:06}", (Uuid::new_v4().as_u128() % 1_000_000)));
        let bind_ip = cmd["bind_lan"]
            .as_bool()
            .unwrap_or(false)
            .then(|| IpAddr::from([0, 0, 0, 0]));
        let _ = self.remote_stop();
        let server = self.runtime.block_on(RemoteServer::start(bind_ip, pin))?;
        let addr = server.addr().to_string();
        let pin_out = server.pin().to_owned();
        let mut guard = self
            .remote
            .lock()
            .map_err(|_| anyhow::anyhow!("remote lock poisoned"))?;
        *guard = Some(server);
        Ok(json!({ "active": true, "addr": addr, "pin": pin_out }))
    }

    fn remote_stop(&self) -> Result<Value> {
        let old = self
            .remote
            .lock()
            .map_err(|_| anyhow::anyhow!("remote lock poisoned"))?
            .take();
        if let Some(server) = old {
            self.runtime.block_on(server.shutdown());
        }
        Ok(json!({ "active": false }))
    }

    fn remote_status(&self) -> Result<Value> {
        let guard = self
            .remote
            .lock()
            .map_err(|_| anyhow::anyhow!("remote lock poisoned"))?;
        if let Some(server) = guard.as_ref() {
            Ok(json!({
                "active": true,
                "addr": server.addr().to_string(),
                "pin": server.pin(),
            }))
        } else {
            Ok(json!({ "active": false }))
        }
    }

    fn remote_poll(&self, cmd: &Value) -> Result<Value> {
        let guard = self
            .remote
            .lock()
            .map_err(|_| anyhow::anyhow!("remote lock poisoned"))?;
        if let Some(server) = guard.as_ref() {
            if let Some(snap) = cmd.get("snapshot") {
                server.set_snapshot(snap.clone());
            }
            let commands = server.drain_commands();
            Ok(json!({ "commands": commands }))
        } else {
            Ok(json!({ "commands": [] }))
        }
    }

    #[cfg(feature = "watch-party")]
    fn party_start(&self, cmd: &Value) -> Result<Value> {
        let pin = cmd["pin"]
            .as_str()
            .map(ToOwned::to_owned)
            .unwrap_or_else(|| format!("{:06}", (Uuid::new_v4().as_u128() % 1_000_000)));
        let bind_ip = cmd["bind_lan"]
            .as_bool()
            .unwrap_or(false)
            .then(|| IpAddr::from([0, 0, 0, 0]));
        let _ = self.party_stop();
        let server = self
            .runtime
            .block_on(watch_party::WatchPartyServer::start(bind_ip, pin))?;
        let status = server.status();
        let mut guard = self
            .party
            .lock()
            .map_err(|_| anyhow::anyhow!("party lock poisoned"))?;
        *guard = Some(server);
        Ok(json!(status))
    }

    #[cfg(feature = "watch-party")]
    fn party_stop(&self) -> Result<Value> {
        let old = self
            .party
            .lock()
            .map_err(|_| anyhow::anyhow!("party lock poisoned"))?
            .take();
        if let Some(server) = old {
            self.runtime.block_on(server.shutdown());
        }
        Ok(json!({ "active": false }))
    }

    #[cfg(feature = "watch-party")]
    fn party_status(&self) -> Result<Value> {
        let guard = self
            .party
            .lock()
            .map_err(|_| anyhow::anyhow!("party lock poisoned"))?;
        if let Some(server) = guard.as_ref() {
            Ok(json!(server.status()))
        } else {
            Ok(json!({ "active": false }))
        }
    }
}

fn clear_dir_files(dir: &Path) -> u64 {
    let mut count = 0u64;
    if let Ok(entries) = std::fs::read_dir(dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_file() && std::fs::remove_file(path).is_ok() {
                count += 1;
            }
        }
    }
    count
}

impl Drop for CoreEngine {
    fn drop(&mut self) {
        let old = self.session.lock().ok().and_then(|mut g| g.take());
        if let Some(active) = old {
            let _ = self.runtime.block_on(active.proxy.shutdown());
        }
        let remote = self.remote.lock().ok().and_then(|mut g| g.take());
        if let Some(server) = remote {
            self.runtime.block_on(server.shutdown());
        }
        #[cfg(feature = "watch-party")]
        {
            let party = self.party.lock().ok().and_then(|mut g| g.take());
            if let Some(server) = party {
                self.runtime.block_on(server.shutdown());
            }
        }
    }
}

fn parse_kind(raw: &str) -> Result<Kind> {
    match raw {
        "movie" => Ok(Kind::Movie),
        "series" => Ok(Kind::Series),
        other => bail!("unknown media kind '{other}'"),
    }
}

fn req_str<'a>(cmd: &'a Value, key: &str) -> Result<&'a str> {
    cmd[key]
        .as_str()
        .with_context(|| format!("missing string field '{key}'"))
}

fn opt_str(cmd: &Value, key: &str) -> Result<Option<String>> {
    match cmd.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => Ok(Some(
            v.as_str()
                .with_context(|| format!("field '{key}' must be a string or null"))?
                .to_owned(),
        )),
    }
}
