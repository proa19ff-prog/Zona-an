//! Desktop smoke runner. Not linked into mobile libraries.
#![forbid(unsafe_code)]
mod probe;
use anyhow::{Context, Result, bail, ensure};
use core_api::{
    catalog::{Catalog, Shelf, data_dir},
    sources::{Kind, Library, OpenDemo, Request, Source, validate},
    streaming::{HttpWindow, LocalFile, MAX_META, Proxy, StreamBackend, Torrent, TorrentOptions},
};
use serde_json::{Value, json};
use std::{
    io::IsTerminal,
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};
use tokio::io::AsyncReadExt;

const HELP: &str = r#"media-cli [--data DIR | --portable] COMMAND
  demo [SEARCH]                  каталог Blender, без сети
  verify-demo                    проверить заголовки Blender через HTTPS и локальный BitTorrent
  verify-file PATH               проверить локальный файл, Range и передачу между двумя пирами
  scan DIR                       обновить библиотеку
  list movie|series [SEARCH]     вывести первую страницу библиотеки
  progress ID POSITION_MS [DURATION_MS]
  bookmark ID on|off
  shelf history|continue|bookmarks
  serve-file ID                  открыть файл библиотеки через Range
  serve-demo ID                  открыть фильм Blender через Range
  serve-torrent FILE INDEX --trackers [BYTES_PER_SECOND]
                                открыть собственный .torrent с его трекерами, индекс с нуля
Сервер останавливается по Ctrl+C. Не передавайте адрес с токеном другим приложениям без необходимости."#;

fn field<'a>(item: &'a Value, name: &str) -> Result<&'a str> {
    item[name].as_str().context("missing string field")
}
fn number(item: &Value, name: &str) -> Result<u64> {
    item[name].as_u64().context("missing integer field")
}
fn print_json(value: &Value) -> Result<()> {
    println!("{}", serde_json::to_string_pretty(value)?);
    Ok(())
}
fn query(kind: Kind, search: &str) -> Request {
    Request::Catalog {
        kind,
        search: search.into(),
        genre: String::new(),
        page: 1,
    }
}

fn demo_backend(item: &Value) -> Result<HttpWindow> {
    let url = field(item, "source")?;
    ensure!(
        reqwest::Url::parse(url)?.host_str() == Some("download.blender.org"),
        "unexpected demo host"
    );
    HttpWindow::new(
        url,
        number(item, "byte_offset")?,
        number(item, "size_bytes")?,
        field(item, "extension")?,
    )
}
async fn serve(backend: Arc<dyn StreamBackend>) -> Result<()> {
    ensure!(
        std::io::stdout().is_terminal(),
        "open in a terminal to keep the session token out of logs"
    );
    let server = Proxy::start(backend).await?;
    println!("{}\nCtrl+C — остановить сервер", server.url());
    let signal = tokio::signal::ctrl_c().await;
    server.shutdown().await?;
    Ok(signal?)
}

async fn check_range(backend: Arc<dyn StreamBackend>, len: u64) -> Result<Vec<u8>> {
    let size = backend.size();
    ensure!(len > 0 && len <= size, "empty file or insufficient data");
    let proxy = Proxy::start(backend).await?;
    let result = async {
        let client = reqwest::Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(30))
            .build()?;
        let head = client
            .head(proxy.url())
            .send()
            .await
            .map_err(reqwest::Error::without_url)?;
        ensure!(
            head.status() == 200 && head.headers()["content-length"] == size.to_string(),
            "incorrect HEAD"
        );
        let reply = client
            .get(proxy.url())
            .header("Range", format!("bytes=0-{}", len - 1))
            .send()
            .await
            .map_err(reqwest::Error::without_url)?;
        ensure!(
            reply.status() == 206,
            "upstream returned HTTP {}",
            reply.status()
        );
        let data = reply.bytes().await.map_err(reqwest::Error::without_url)?;
        ensure!(data.len() as u64 == len, "short Range");
        Ok::<_, anyhow::Error>(data.to_vec())
    }
    .await;
    proxy.shutdown().await?;
    result
}

async fn verify_demo() -> Result<()> {
    let entries = OpenDemo.request(query(Kind::Movie, "")).await?;
    validate("catalog", &entries)?;
    for item in entries.as_array().context("missing demo entries")? {
        let id = field(item, "id")?;
        let streams = OpenDemo
            .request(Request::Streams(Kind::Movie, id.into()))
            .await?;
        validate("streams", &streams)?;
        for stream in streams.as_array().context("stream array")? {
            let source = demo_backend(stream)?;
            let len = source.size();
            // The first 16 bytes are container identification only. No film cache.
            let prefix = check_range(Arc::new(source), 16)
                .await
                .with_context(|| format!("Blender {id} {}", stream["quality"]))?;
            match field(stream, "extension")? {
                "mkv" => ensure!(
                    prefix.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]),
                    "invalid EBML"
                ),
                _ => ensure!(prefix.get(4..8) == Some(b"ftyp"), "invalid MP4"),
            }
            probe::roundtrip(&prefix, 256 * 1024).await?;
            println!(
                "{id} {} | {len} B | HEAD + 206 | container header OK | localhost BT OK",
                field(stream, "quality")?
            );
        }
    }
    Ok(())
}
async fn verify_file(path: &str) -> Result<()> {
    let mut original = tokio::fs::File::open(path).await?;
    let size = original.metadata().await?.len();
    let mut expected = vec![0; size.min(2 * 1024 * 1024) as usize];
    original.read_exact(&mut expected).await?;
    let source = LocalFile::new(original.into_std().await, path)?;
    let bytes = check_range(Arc::new(source), expected.len() as u64).await?;
    ensure!(expected == bytes, "file range mismatch");
    probe::roundtrip(&bytes, 256 * 1024).await?;
    println!(
        "local {size} B | {} B checked | HEAD + 206 | localhost BT + seek OK",
        bytes.len()
    );
    Ok(())
}

#[tokio::main(worker_threads = 2)]
async fn main() -> Result<()> {
    let mut args = std::env::args().skip(1).peekable();
    let home = std::env::current_dir()?.join("data");
    let dir = match args.peek().map(String::as_str) {
        Some("--data") => {
            args.next();
            PathBuf::from(args.next().context("--data DIR")?)
        }
        Some("--portable") => {
            args.next();
            data_dir(&std::env::current_exe()?, true, &home)?
        }
        _ => data_dir(&std::env::current_exe()?, false, &home)?,
    };
    let args = args.collect::<Vec<_>>();
    let arg = |i: usize| {
        args.get(i)
            .map(String::as_str)
            .context("missing argument, see --help")
    };
    let cmd = args.first().map(String::as_str).unwrap_or("--help");
    match cmd {
        "--help" | "-h" => {
            println!("{HELP}");
            return Ok(());
        }
        "demo" => {
            return print_json(
                &OpenDemo
                    .request(query(Kind::Movie, arg(1).unwrap_or("")))
                    .await?,
            );
        }
        "verify-demo" => return verify_demo().await,
        "verify-file" => return verify_file(arg(1)?).await,
        "serve-demo" => {
            let streams = OpenDemo
                .request(Request::Streams(Kind::Movie, arg(1)?.into()))
                .await?;
            return serve(Arc::new(demo_backend(&streams[0])?)).await;
        }
        "serve-torrent" => {
            ensure!(arg(3)? == "--trackers", "explicit --trackers required");
            let mut meta = Vec::new();
            tokio::fs::File::open(arg(1)?)
                .await?
                .take(MAX_META as u64 + 1)
                .read_to_end(&mut meta)
                .await?;
            let mut options = TorrentOptions::potato(&dir.join("cache"));
            options.use_trackers = true;
            options.download_bps = args.get(4).map(|s| s.parse()).transpose()?;
            return serve(Arc::new(
                Torrent::from_bytes(meta, arg(2)?.parse()?, options).await?,
            ))
            .await;
        }
        _ => {}
    }
    let lib = Library::new(tokio::task::spawn_blocking(move || Catalog::open(&dir)).await??);
    let output = match cmd {
        "scan" => json!({"indexed":lib.scan(Path::new(arg(1)?)).await?}),
        "list" => {
            let kind = match arg(1)? {
                "movie" => Kind::Movie,
                "series" => Kind::Series,
                _ => bail!("movie or series required"),
            };
            lib.request(query(kind, arg(2).unwrap_or(""))).await?
        }
        "shelf" => {
            let shelf = match arg(1)? {
                "history" => Shelf::History,
                "continue" => Shelf::Continue,
                "bookmarks" => Shelf::Bookmarks,
                _ => bail!("unknown shelf"),
            };
            json!(lib.run(move |db| db.shelf(shelf, 1)).await?)
        }
        "bookmark" | "progress" => {
            let id = arg(1)?.parse::<i64>()?;
            let key = id.to_string();
            let operation = cmd.to_owned();
            let value = arg(2)?.to_owned();
            let duration = args.get(3).map(|d| d.parse()).transpose()?;
            lib.run(move |db| {
                db.video(id)?;
                if operation == "progress" {
                    db.save_position("local-library", &key, value.parse()?, duration)?;
                } else {
                    db.bookmark(
                        "local-library",
                        &key,
                        match value.as_str() {
                            "on" => true,
                            "off" => false,
                            _ => bail!("on/off required"),
                        },
                    )?;
                }
                Ok(json!(db.progress("local-library", &key)?))
            })
            .await?
        }
        "serve-file" => {
            let id = arg(1)?.parse()?;
            let video = lib.run(move |db| db.video(id)).await?;
            let file = lib.open(&format!("local:{id}")).await?;
            return serve(Arc::new(LocalFile::new(file, &video.extension)?)).await;
        }
        _ => bail!("unknown command, see --help"),
    };
    print_json(&output)
}
