use crate::{
    Reader, StreamBackend,
    cache::{Cache, Factory},
    video_mime,
};
use anyhow::{Context, Result, ensure};
use async_trait::async_trait;
use axum::body::Bytes;
use futures_util::TryStreamExt;
use librqbit::{
    AddTorrent, AddTorrentOptions, ManagedTorrent, Session, SessionOptions, limits::LimitsConfig,
    storage::StorageFactoryExt,
};
use std::{
    io::{self, SeekFrom},
    net::SocketAddr,
    num::NonZeroU32,
    ops::Range,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncSeekExt},
    sync::Mutex as AsyncMutex,
    task::JoinSet,
};
use tokio_util::{io::StreamReader, sync::CancellationToken};

pub const MAX_META: usize = 4 * 1024 * 1024;

#[derive(Clone)]
pub struct TorrentOptions {
    pub cache_dir: PathBuf,
    pub cache_bytes: u64,
    pub max_peers: usize,
    pub download_bps: Option<NonZeroU32>,
    pub initial_peers: Vec<SocketAddr>,
    pub use_trackers: bool,
}
impl TorrentOptions {
    pub fn potato(cache_dir: &Path) -> Self {
        Self {
            cache_dir: cache_dir.to_path_buf(),
            cache_bytes: 256 * 1024 * 1024,
            max_peers: 25,
            download_bps: None,
            initial_peers: vec![],
            use_trackers: false,
        }
    }
}

/// Positions are file-relative even for an unaligned file in a multi-file torrent.
/// Each position creates a real rqbit streaming cursor with sequential lookahead.
pub fn priority_offsets(file_offset: u64, size: u64, piece: u64) -> Result<Vec<u64>> {
    ensure!(piece != 0 && size != 0, "invalid torrent geometry");
    let last = file_offset
        .checked_add(size - 1)
        .context("offset overflow")?;
    let tail = last / piece * piece;
    let mut offsets = vec![0];
    if tail > file_offset {
        offsets.push(tail - file_offset)
    }
    Ok(offsets)
}

struct SourceInfo {
    file_id: usize,
    size: u64,
    piece: u64,
    offset: u64,
    mime: &'static str,
}
fn inspect(meta: &[u8], file_id: usize) -> Result<SourceInfo> {
    ensure!(meta.len() <= MAX_META, "torrent metadata limit");
    let torrent = librqbit::torrent_from_bytes(meta)?;
    let raw = torrent.info.data;
    let piece = u64::from(raw.piece_length);
    ensure!(
        (16384..=16 * 1024 * 1024).contains(&piece) && piece.is_power_of_two(),
        "unsupported piece size"
    );
    let total = if let Some(files) = &raw.files {
        ensure!(files.len() <= 16384, "too many files");
        files
            .iter()
            .try_fold(0u64, |sum, f| sum.checked_add(f.length))
            .context("size overflow")?
    } else {
        raw.length.context("missing length")?
    };
    ensure!(
        total > 0
            && total <= 1024 * 1024 * 1024 * 1024
            && total.div_ceil(piece) * 20 == raw.pieces.as_ref().len() as u64,
        "bad piece table"
    );
    let info = raw.validate()?;
    let mut chosen = None;
    for (index, f) in info.iter_file_details_ext().enumerate() {
        ensure!(
            !f.details.attrs().symlink,
            "symbolic links are not supported"
        );
        for name in f.details.filename.iter_components_bytes() {
            ensure!(
                !name.is_empty()
                    && name != b"."
                    && name != b".."
                    && !name.iter().any(|b| matches!(*b, b'/' | b'\\' | b':' | 0)),
                "unsafe file component"
            );
        }
        if file_id == index {
            let mime = video_mime(&f.details.filename.to_pathbuf().to_string_lossy());
            ensure!(
                mime.starts_with("video/") && f.details.len > 0 && !f.details.attrs().padding,
                "not a video"
            );
            chosen = Some(SourceInfo {
                file_id,
                size: f.details.len,
                offset: f.offset,
                piece,
                mime,
            });
        }
    }
    chosen.context("no such torrent file")
}

struct Generation {
    handle: Arc<ManagedTorrent>,
    cache: Arc<Mutex<Cache>>,
    // Keep the final-piece cursor registered between HTTP range requests.
    // With no whole files selected, losing all cursors disconnects seeders.
    tail: Option<Reader>,
    probes: JoinSet<()>,
}
struct Engine {
    session: Arc<Session>,
    options: TorrentOptions,
    meta: Bytes,
    info: SourceInfo,
    current: AsyncMutex<Option<Generation>>,
    cancel: CancellationToken,
}
impl Engine {
    async fn reader(&self, position: u64, reload: bool) -> Result<Reader> {
        let mut current = self.current.lock().await;
        ensure!(!self.cancel.is_cancelled(), "session stopped");
        // rqbit retains a verified-piece bitmap. After an LRU miss, replace
        // the handle and its bitmap before re-fetching rather than serving a reused slot.
        if reload {
            let old = current.take().context("stale handle")?;
            self.session.delete(old.handle.id().into(), false).await?;
            drop(old);
        }
        if current.is_none() {
            let dir = self.options.cache_dir.clone();
            let temp = tokio::task::spawn_blocking(move || tempfile::tempfile_in(dir)).await??;
            let cache = Arc::new(Mutex::new(Cache::new(
                temp,
                self.info.piece,
                self.options.cache_bytes,
            )?));
            let opts = AddTorrentOptions {
                paused: true,
                // No background whole-torrent download. Only active stream cursors queue pieces.
                only_files: Some(Vec::new()),
                storage_factory: Some(Factory(cache.clone()).boxed()),
                initial_peers: Some(self.options.initial_peers.clone()),
                disable_trackers: !self.options.use_trackers,
                ..Default::default()
            };
            let handle = self
                .session
                .add_torrent(AddTorrent::from_bytes(self.meta.clone()), Some(opts))
                .await?
                .into_handle()
                .context("no torrent handle")?;
            *current = Some(Generation {
                handle,
                cache,
                tail: None,
                probes: JoinSet::new(),
            });
        }
        let generation = current.as_mut().context("session missing")?;
        let handle = &generation.handle;
        let mut stream = handle.clone().stream(self.info.file_id).await?;
        stream.seek(SeekFrom::Start(position)).await?;
        if handle.is_paused() {
            let mut offsets = priority_offsets(self.info.offset, self.info.size, self.info.piece)?;
            let mut tail = handle.clone().stream(self.info.file_id).await?;
            tail.seek(SeekFrom::Start(offsets.pop().context("missing endpoint")?))
                .await?;
            generation.tail = Some(Box::pin(tail));
            for offset in offsets {
                if offset == position {
                    continue;
                }
                let mut probe = handle.clone().stream(self.info.file_id).await?;
                probe.seek(SeekFrom::Start(offset)).await?;
                generation.probes.spawn(async move {
                    let _ = tokio::time::timeout(Duration::from_secs(12), probe.read_u8()).await;
                });
            }
            self.session.unpause(handle).await?;
        }
        Ok(Box::pin(stream))
    }
    async fn has_evictions(&self) -> bool {
        self.current
            .lock()
            .await
            .as_ref()
            .is_some_and(|g| g.cache.lock().is_ok_and(|c| c.evictions > 0))
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        self.cancel.cancel()
    }
}
pub struct Torrent(Arc<Engine>);
impl Torrent {
    pub async fn from_bytes(data: Vec<u8>, file_id: usize, opts: TorrentOptions) -> Result<Self> {
        let info = inspect(&data, file_id)?;
        ensure!((1..=128).contains(&opts.max_peers), "invalid peer limit");
        ensure!(
            opts.cache_bytes / info.piece >= opts.max_peers as u64 + 3,
            "increase cache or reduce peers"
        );
        ensure!(
            opts.download_bps.is_none_or(|v| v.get() >= 16384),
            "rate must allow a full chunk"
        );
        ensure!(
            opts.use_trackers || !opts.initial_peers.is_empty(),
            "no peer source"
        );
        tokio::fs::create_dir_all(&opts.cache_dir).await?;
        let cancel = CancellationToken::new();
        let session = Session::new_with_opts(
            opts.cache_dir.clone(),
            SessionOptions {
                dht: None,
                disable_trackers: !opts.use_trackers,
                disable_local_service_discovery: true,
                listen: None,
                peer_limit: Some(opts.max_peers),
                disable_upload: true,
                ratelimits: LimitsConfig {
                    download_bps: opts.download_bps,
                    upload_bps: None,
                },
                cancellation_token: Some(cancel.clone()),
                ..Default::default()
            },
        )
        .await?;
        Ok(Self(Arc::new(Engine {
            session,
            meta: data.into(),
            options: opts,
            info,
            current: AsyncMutex::new(None),
            cancel,
        })))
    }
}
#[async_trait]
impl StreamBackend for Torrent {
    fn size(&self) -> u64 {
        self.0.info.size
    }
    fn mime(&self) -> &'static str {
        self.0.info.mime
    }
    async fn open(&self, r: Range<u64>) -> Result<Reader> {
        ensure!(
            r.start < r.end && r.end <= self.size(),
            "invalid torrent range"
        );
        let engine = self.0.clone();
        let mut reader = engine.reader(r.start, false).await?;
        let chunks = async_stream::try_stream! {
            let mut pos=r.start;
            let mut retried=false;
            while pos<r.end{
                let mut buf=vec![0;(r.end-pos).min(65536) as usize];
                match reader.read(&mut buf).await{
                    Ok(0)=>Err(io::Error::from(io::ErrorKind::UnexpectedEof))?,
                    Ok(n)=>{pos+=n as u64;buf.truncate(n);retried=false;yield Bytes::from(buf);}
                    Err(_) if !retried && engine.has_evictions().await=>{
                        retried=true;
                        drop(reader);
                        reader=engine.reader(pos,true).await.map_err(io::Error::other)?;
                    }
                    Err(e)=>Err(e)?,
                }
            }
        };
        Ok(Box::pin(StreamReader::new(
            chunks.map_err(|e: io::Error| e),
        )))
    }
    async fn shutdown(&self) {
        self.0.cancel.cancel();
        if let Some(old) = self.0.current.lock().await.take() {
            let _ = self.0.session.delete(old.handle.id().into(), false).await;
        }
        self.0.session.stop().await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn unsafe_or_inconsistent_metadata_is_rejected() -> Result<()> {
        let meta = |name: &str| {
            format!(
            "d4:infod6:lengthi12e4:name{}:{}12:piece lengthi16384e6:pieces20:aaaaaaaaaaaaaaaaaaaaee",
            name.len(), name
        ).into_bytes()
        };
        assert_eq!(inspect(&meta("safe.mp4"), 0)?.size, 12);
        assert!(inspect(&meta("safe.mp4"), 1).is_err());
        for name in ["../bad.mp4", "C:\\bad.mp4", "/bad.mp4", "bad.txt"] {
            assert!(inspect(&meta(name), 0).is_err());
        }
        assert!(inspect(b"de", 0).is_err());
        Ok(())
    }
    #[test]
    fn endpoints_and_unaligned_offsets() -> Result<()> {
        assert_eq!(priority_offsets(0, 20, 4)?, [0, 16]);
        assert_eq!(priority_offsets(3, 10, 4)?, [0, 9]);
        assert_eq!(priority_offsets(2, 2, 4)?, [0]);
        assert!(priority_offsets(u64::MAX, 2, 4).is_err());
        assert!(priority_offsets(0, 0, 4).is_err());
        Ok(())
    }
}
