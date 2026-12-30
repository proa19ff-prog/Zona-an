use super::*;
use axum::{
    Router,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
};
use tokio::io::AsyncReadExt;

const WINDOW: usize = 2 * 1024 * 1024;
const OFFSET: usize = 82;

async fn mock_origin(headers: HeaderMap) -> impl IntoResponse {
    let first = OFFSET + 5;
    let second = first + WINDOW;
    let (pos, size, byte) = match headers["range"].to_str().unwrap_or_default() {
        r if r == format!("bytes={first}-{}", second - 1) => (first, WINDOW, 1),
        r if r == format!("bytes={second}-{}", second + 6) => (second, 7, 2),
        _ => (0, 1, 3), // server ignored the requested offset
    };
    (
        StatusCode::PARTIAL_CONTENT,
        [(
            "Content-Range",
            format!("bytes {pos}-{}/{}", pos + size - 1, second + 12),
        )],
        vec![byte as u8; size],
    )
}

#[tokio::test]
async fn window_clips_origin_ranges_and_rejects_misaligned_replies() -> Result<()> {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let url = format!("http://{}", listener.local_addr()?);
    let size = (WINDOW + 12) as u64;
    assert!(HttpWindow::new(&url, OFFSET as u64, size, "mkv").is_err());
    assert!(HttpWindow::new("https://example.invalid", u64::MAX, 1, "mkv").is_err());
    let source = HttpWindow {
        url: reqwest::Url::parse(&url)?,
        client: reqwest::Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(5))
            .build()?,
        offset: OFFSET as u64,
        size,
        mime: video_mime("mkv"),
    };
    let origin =
        tokio::spawn(
            async move { axum::serve(listener, Router::new().fallback(mock_origin)).await },
        );
    assert!(source.open(0..1).await.is_err());
    assert!(source.open(0..size + 1).await.is_err());
    let mut reader = source.open(5..size).await?;
    let mut bytes = vec![];
    reader.read_to_end(&mut bytes).await?;
    assert!(bytes[..WINDOW].iter().all(|&b| b == 1));
    assert_eq!(bytes[WINDOW..], [2; 7]);
    origin.abort();
    Ok(())
}
