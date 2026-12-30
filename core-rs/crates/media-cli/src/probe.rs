//! CLI verification with one localhost seeder.
use anyhow::{Context, Result, ensure};
use core_api::streaming::{Proxy, Torrent, TorrentOptions};
use librqbit::{
    AddTorrent, AddTorrentOptions, CreateTorrentOptions, ListenerOptions, Session, SessionOptions,
    spawn_utils::BlockingSpawner,
};
use std::{net::Ipv4Addr, time::Duration};
use tokio::time::timeout;

/// Construct a private test transfer and verify the data across BT -> cache -> HTTP.
pub async fn roundtrip(bytes: &[u8], cache_bytes: u64) -> Result<()> {
    ensure!(
        !bytes.is_empty() && bytes.len() <= 16 * 1024 * 1024,
        "probe requires 1 B to 16 MiB"
    );
    let temp = tempfile::tempdir()?;
    let input = temp.path().join("probe.mp4");
    tokio::fs::write(&input, bytes).await?;
    let meta = librqbit::create_torrent(
        &input,
        CreateTorrentOptions {
            piece_length: Some(16384),
            ..Default::default()
        },
        &BlockingSpawner::new(4),
    )
    .await?
    .as_bytes()?;
    let seed = Session::new_with_opts(
        temp.path().to_owned(),
        SessionOptions {
            listen: Some(ListenerOptions {
                listen_addr: (Ipv4Addr::LOCALHOST, 0).into(),
                ..Default::default()
            }),
            dht: None,
            disable_local_service_discovery: true,
            disable_trackers: true,
            peer_limit: Some(1),
            ..Default::default()
        },
    )
    .await?;
    let result = timeout(Duration::from_secs(30), async {
        let handle = seed
            .add_torrent(
                AddTorrent::from_bytes(meta.clone()),
                Some(AddTorrentOptions {
                    overwrite: true,
                    ..Default::default()
                }),
            )
            .await?
            .into_handle()
            .context("missing seed")?;
        handle.wait_until_completed().await?;
        let addr = seed.listen_addr().context("seeder address")?;
        ensure!(addr.ip().is_loopback(), "nonlocal seeder");
        let mut options = TorrentOptions::potato(temp.path());
        options.initial_peers.push(addr);
        options.cache_bytes = cache_bytes;
        options.max_peers = 1;
        let torrent = Torrent::from_bytes(meta.to_vec(), 0, options).await?;
        let proxy = Proxy::start(std::sync::Arc::new(torrent)).await?;
        let checks = async {
            let client = reqwest::Client::builder()
                .no_proxy()
                .timeout(Duration::from_secs(12))
                .build()?;
            // Read sequentially across the cache limit before seeking backwards.
            for (start, count) in [
                (0, bytes.len()),
                (bytes.len().saturating_sub(1000), 1000),
                (bytes.len() / 2, 32768),
                (0, 32768),
            ] {
                let end = (start + count).min(bytes.len());
                let response = client
                    .get(proxy.url())
                    .header("Range", format!("bytes={start}-{}", end - 1))
                    .send()
                    .await
                    .map_err(reqwest::Error::without_url)?;
                ensure!(
                    response.status() == 206,
                    "BT proxy returned {}",
                    response.status()
                );
                let mut pos = start;
                let mut response = response;
                while let Some(chunk) = response
                    .chunk()
                    .await
                    .map_err(reqwest::Error::without_url)
                    .with_context(|| format!("BT read at {pos}"))?
                {
                    let next = pos + chunk.len();
                    ensure!(
                        next <= end && chunk.as_ref() == &bytes[pos..next],
                        "incorrect range at {pos}"
                    );
                    pos = next;
                }
                ensure!(pos == end, "short range at {pos}");
            }
            Ok::<_, anyhow::Error>(())
        }
        .await;
        proxy.shutdown().await?;
        checks
    })
    .await;
    seed.stop().await;
    result?
}

#[cfg(test)]
mod tests {
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn local_torrent_ranges() -> anyhow::Result<()> {
        let bytes: Vec<_> = (0..1_000_123).map(|i| (i % 251) as u8).collect();
        super::roundtrip(&bytes, 2 * 1024 * 1024).await
    }
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn seek_beyond_cache() -> anyhow::Result<()> {
        let bytes: Vec<_> = (0..1_000_123).map(|i| (i % 251) as u8).collect();
        super::roundtrip(&bytes, 256 * 1024).await
    }
}
