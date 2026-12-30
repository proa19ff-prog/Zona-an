use anyhow::{Context, Result};
use p2p_proxy::{LocalFile, Proxy, Reader, StreamBackend, async_trait};
use std::{
    io::Write,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};
use tokio::time::timeout;

#[tokio::test]
async fn authenticated_file_and_shutdown() -> Result<()> {
    let mut file = tempfile::tempfile()?;
    file.write_all(b"0123456789")?;
    let source = Arc::new(LocalFile::new(file, "test.mkv")?);
    let server = Proxy::start(source.clone()).await?;
    let url = server.url();
    let client = reqwest::Client::builder()
        .no_proxy()
        .timeout(Duration::from_secs(3))
        .build()?;
    let base = url.split("/play/").next().context("no token")?;
    assert!(base.starts_with("http://127.0.0.1:"));
    for path in ["/", "/play/no", "/play/..%2fother", "/manifest.json"] {
        assert_eq!(
            client.get(format!("{base}{path}")).send().await?.status(),
            404
        );
    }
    let head = client.head(&url).send().await?;
    assert_eq!(head.status(), 200);
    assert_eq!(head.headers()["content-length"], "10");
    assert_eq!(head.headers()["accept-ranges"], "bytes");
    assert_eq!(head.headers()["content-type"], "video/x-matroska");
    assert!(head.bytes().await?.is_empty());
    let partial = client.head(&url).header("Range", "bytes=-3").send().await?;
    assert_eq!(partial.status(), 206);
    assert_eq!(partial.headers()["content-range"], "bytes 7-9/10");
    let part = client.get(&url).header("Range", "bytes=2-5").send().await?;
    assert_eq!(part.status(), 206);
    assert_eq!(part.headers()["content-length"], "4");
    assert_eq!(part.headers()["content-range"], "bytes 2-5/10");
    assert_eq!(part.bytes().await?.as_ref(), b"2345");
    assert_eq!(
        client.get(&url).send().await?.bytes().await?.as_ref(),
        b"0123456789"
    );
    for r in ["bytes=10-", "bytes=4-2", "bytes=0-1,3-4"] {
        let invalid = client.get(&url).header("Range", r).send().await?;
        assert_eq!(invalid.status(), 416);
        assert_eq!(invalid.headers()["content-range"], "bytes */10");
    }
    assert_eq!(client.post(&url).send().await?.status(), 405);
    server.shutdown().await?;
    assert!(client.get(&url).send().await.is_err());
    let next = Proxy::start(source).await?;
    assert_ne!(url.rsplit('/').next(), next.url().rsplit('/').next());
    next.shutdown().await?;
    Ok(())
}

#[tokio::test]
async fn empty_file() -> Result<()> {
    let server = Proxy::start(Arc::new(LocalFile::new(tempfile::tempfile()?, "x.mp4")?)).await?;
    let resp = reqwest::Client::builder()
        .no_proxy()
        .build()?
        .get(server.url())
        .send()
        .await?;
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-length"], "0");
    server.shutdown().await?;
    Ok(())
}

struct Pending(Arc<AtomicUsize>);
struct DropGuard(Arc<AtomicUsize>);
impl Drop for DropGuard {
    fn drop(&mut self) {
        self.0.fetch_add(1, Ordering::SeqCst);
    }
}
#[async_trait]
impl StreamBackend for Pending {
    fn size(&self) -> u64 {
        100
    }
    fn mime(&self) -> &'static str {
        "video/mp4"
    }
    async fn open(&self, r: std::ops::Range<u64>) -> Result<Reader> {
        if r.start == 0 {
            let _guard = DropGuard(self.0.clone());
            self.0.fetch_add(1, Ordering::SeqCst);
            std::future::pending::<()>().await;
        }
        if r.start == 1 {
            use tokio::io::{AsyncReadExt, AsyncWriteExt};
            let (mut writer, reader) = tokio::io::duplex(8);
            writer.write_all(&[1]).await?;
            let released = self.0.clone();
            tokio::spawn(async move {
                let _ = writer.read_u8().await;
                released.fetch_add(1, Ordering::SeqCst);
            });
            return Ok(Box::pin(reader));
        }
        Ok(Box::pin(tokio::io::repeat(7)))
    }
}
#[tokio::test]
async fn seek_interrupts_blocked_body() -> Result<()> {
    let released = Arc::new(AtomicUsize::new(0));
    let server = Proxy::start(Arc::new(Pending(released.clone()))).await?;
    let client = reqwest::Client::builder()
        .no_proxy()
        .timeout(Duration::from_secs(3))
        .build()?;
    let mut first = client
        .get(server.url())
        .header("Range", "bytes=1-")
        .send()
        .await?;
    assert_eq!(first.chunk().await?.context("no first byte")?.as_ref(), [1]);
    let second = client
        .get(server.url())
        .header("Range", "bytes=99-")
        .send()
        .await?;
    assert_eq!(second.bytes().await?.as_ref(), [7]);
    assert!(
        timeout(Duration::from_secs(1), first.bytes())
            .await?
            .is_err()
    );
    timeout(Duration::from_secs(1), async {
        while released.load(Ordering::SeqCst) == 0 {
            tokio::task::yield_now().await;
        }
    })
    .await?;
    server.shutdown().await?;
    Ok(())
}
#[tokio::test]
async fn seek_cancels_pending_open_but_head_does_not() -> Result<()> {
    let progress = Arc::new(AtomicUsize::new(0));
    let server = Proxy::start(Arc::new(Pending(progress.clone()))).await?;
    let client = reqwest::Client::builder()
        .no_proxy()
        .timeout(Duration::from_secs(3))
        .build()?;
    let old = tokio::spawn(client.get(server.url()).send());
    timeout(Duration::from_secs(1), async {
        while progress.load(Ordering::SeqCst) == 0 {
            tokio::task::yield_now().await
        }
    })
    .await?;
    client.head(server.url()).send().await?;
    assert_eq!(progress.load(Ordering::SeqCst), 1);
    let data = client
        .get(server.url())
        .header("Range", "bytes=99-")
        .send()
        .await?
        .bytes()
        .await?;
    assert_eq!(data.as_ref(), [7]);
    assert_eq!(timeout(Duration::from_secs(1), old).await???.status(), 409);
    assert_eq!(progress.load(Ordering::SeqCst), 2);
    server.shutdown().await?;
    Ok(())
}
