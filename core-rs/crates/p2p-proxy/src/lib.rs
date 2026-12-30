//! One loopback playback session. Neither the file path nor remote headers are public routes.
#![forbid(unsafe_code)]
mod cache;
#[cfg(test)]
mod http_tests;
mod range;
mod server;
mod torrent;
use anyhow::{Context, Result, ensure};
pub use async_trait::async_trait;
use futures_util::TryStreamExt;
pub use range::parse_range;
pub use server::Proxy;
use std::sync::{Arc, Mutex};
use std::{io, ops::Range, pin::Pin, time::Duration};
use tokio::io::AsyncRead;
use tokio_util::io::StreamReader;
pub use torrent::{MAX_META, Torrent, TorrentOptions, priority_offsets};

pub type Reader = Pin<Box<dyn AsyncRead + Send>>;

#[async_trait]
pub trait StreamBackend: Send + Sync + 'static {
    fn size(&self) -> u64;
    fn mime(&self) -> &'static str;
    async fn open(&self, range: Range<u64>) -> Result<Reader>;
    async fn shutdown(&self) {}
}

pub fn video_mime(name: &str) -> &'static str {
    match name
        .rsplit('.')
        .next()
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "mp4" | "m4v" => "video/mp4",
        "webm" => "video/webm",
        "mkv" => "video/x-matroska",
        "avi" => "video/x-msvideo",
        "mov" => "video/quicktime",
        _ => "application/octet-stream",
    }
}

pub struct LocalFile {
    file: Arc<Mutex<std::fs::File>>,
    size: u64,
    mime: &'static str,
}

impl LocalFile {
    pub fn new(file: std::fs::File, name: &str) -> Result<Self> {
        let meta = file.metadata()?;
        ensure!(meta.is_file(), "not a regular file");
        Ok(Self {
            file: Arc::new(Mutex::new(file)),
            size: meta.len(),
            mime: video_mime(name),
        })
    }
}
#[async_trait]
impl StreamBackend for LocalFile {
    fn size(&self) -> u64 {
        self.size
    }
    fn mime(&self) -> &'static str {
        self.mime
    }
    async fn open(&self, r: Range<u64>) -> Result<Reader> {
        // A cancelled spawn_blocking can finish late. Seek and read atomically
        // on the already authorized handle, never reopen the file by path.
        ensure!(r.start <= r.end && r.end <= self.size, "bad file range");
        let file = self.file.clone();
        let source = futures_util::stream::try_unfold(r, move |mut r| {
            let file = file.clone();
            async move {
                if r.is_empty() {
                    return Ok::<_, io::Error>(None);
                }
                let bytes = tokio::task::spawn_blocking(move || {
                    use std::io::{Read, Seek};
                    let mut buf = vec![0u8; (r.end - r.start).min(65536) as usize];
                    let mut reader = file.lock().map_err(|_| io::Error::other("file lock"))?;
                    reader.seek(io::SeekFrom::Start(r.start))?;
                    reader.read_exact(&mut buf)?;
                    Ok::<_, io::Error>(axum::body::Bytes::from(buf))
                })
                .await??;
                r.start += bytes.len() as u64;
                Ok(Some((bytes, r)))
            }
        });
        Ok(Box::pin(StreamReader::new(source)))
    }
}

/// Byte window on a trusted HTTPS object, e.g. a STORE member of a Blender distribution.
#[derive(Clone)]
pub struct HttpWindow {
    url: reqwest::Url,
    client: reqwest::Client,
    offset: u64,
    size: u64,
    mime: &'static str,
}
impl HttpWindow {
    pub fn new(url: &str, offset: u64, size: u64, name: &str) -> Result<Self> {
        let url = reqwest::Url::parse(url)?;
        ensure!(
            url.scheme() == "https"
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none(),
            "invalid HTTPS URL"
        );
        ensure!(
            size > 0 && offset.checked_add(size).is_some(),
            "invalid byte window"
        );
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(8))
            .read_timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::none())
            .build()?;
        Ok(Self {
            url,
            client,
            offset,
            size,
            mime: video_mime(name),
        })
    }
    // Keep an open-ended player request bounded on the origin, too.
    async fn fetch(&self, start: u64, limit: u64) -> Result<(reqwest::Response, u64)> {
        let next = start.saturating_add(2 * 1024 * 1024).min(limit);
        let end = next - 1;
        let mut retries = 0;
        let reply = loop {
            match self
                .client
                .get(self.url.clone())
                .header("accept-encoding", "identity")
                .header("range", format!("bytes={start}-{end}"))
                .send()
                .await
            {
                Err(e) if e.is_connect() && retries < 2 => {
                    retries += 1;
                    tokio::time::sleep(Duration::from_millis(150 * retries)).await;
                }
                result => break result.map_err(reqwest::Error::without_url)?,
            }
        };
        ensure!(
            reply.status() == 206,
            "upstream HTTP {} did not honor Range",
            reply.status()
        );
        let header = reply
            .headers()
            .get("content-range")
            .context("missing Content-Range")?
            .to_str()?;
        ensure!(
            header
                .strip_prefix(&format!("bytes {start}-{end}/"))
                .and_then(|total| total.parse::<u64>().ok())
                .is_some_and(|total| total >= self.offset + self.size)
                && reply.content_length().is_none_or(|n| n == next - start),
            "incorrect upstream Content-Range"
        );
        Ok((reply, next))
    }
}
#[async_trait]
impl StreamBackend for HttpWindow {
    fn size(&self) -> u64 {
        self.size
    }
    fn mime(&self) -> &'static str {
        self.mime
    }
    async fn open(&self, r: Range<u64>) -> Result<Reader> {
        ensure!(r.start < r.end && r.end <= self.size, "bad HTTP range");
        let mut pos = self.offset + r.start;
        let limit = self.offset + r.end;
        let (mut reply, mut next) = self.fetch(pos, limit).await?;
        let source = self.clone();
        let stream = async_stream::try_stream! {
            loop {
                while let Some(bytes) = reply.chunk().await.map_err(reqwest::Error::without_url).map_err(io::Error::other)? {
                    if bytes.len() as u64 > next - pos {
                        Err(io::Error::from(io::ErrorKind::InvalidData))?;
                    }
                    pos += bytes.len() as u64;
                    yield bytes;
                }
                if pos != next {
                    Err(io::Error::from(io::ErrorKind::UnexpectedEof))?;
                }
                if pos == limit { break; }
                (reply, next) = source.fetch(pos, limit).await.map_err(io::Error::other)?;
            }
        };
        Ok(Box::pin(StreamReader::new(
            stream.map_err(|e: io::Error| e),
        )))
    }
}
