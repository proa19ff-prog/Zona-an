//! Minimal WebDAV client for directory listing (PROPFIND) and history backups.
//! Strictly rejects redirects, non-HTTPS remote URLs, and oversized payloads.
#![forbid(unsafe_code)]

use anyhow::{Context, Result, ensure};
use reqwest::{Client, Method, Url, redirect::Policy};
use serde::{Deserialize, Serialize};
use std::time::Duration;

const MAX_RESPONSE_BYTES: usize = 2 * 1024 * 1024;
const VIDEO_EXTS: &[&str] = &["mkv", "mp4", "avi", "webm", "m4v", "mov"];

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WebDavEntry {
    pub href: String,
    pub name: String,
    pub is_collection: bool,
    pub is_video: bool,
}

#[derive(Clone)]
pub struct WebDavClient {
    base: Url,
    client: Client,
    username: Option<String>,
    password: Option<String>,
}

impl WebDavClient {
    pub fn new(
        base_url: &str,
        username: Option<String>,
        password: Option<String>,
        timeout: Duration,
    ) -> Result<Self> {
        let base = Url::parse(base_url).context("invalid WebDAV URL")?;
        let is_loopback = matches!(base.host_str(), Some("127.0.0.1" | "localhost" | "::1"));
        ensure!(
            (base.scheme() == "https" || (base.scheme() == "http" && is_loopback))
                && base.has_host(),
            "WebDAV requires HTTPS (or loopback HTTP)"
        );
        ensure!(
            timeout >= Duration::from_millis(200) && timeout <= Duration::from_secs(30),
            "invalid WebDAV timeout"
        );
        let client = Client::builder()
            .redirect(Policy::none())
            .connect_timeout(timeout.min(Duration::from_secs(10)))
            .timeout(timeout)
            .build()?;
        Ok(Self {
            base,
            client,
            username,
            password,
        })
    }

    pub async fn list(&self) -> Result<Vec<WebDavEntry>> {
        let method = Method::from_bytes(b"PROPFIND")?;
        let mut req = self
            .client
            .request(method, self.base.clone())
            .header("Depth", "1")
            .header("Content-Type", "application/xml; charset=utf-8")
            .body(
                r#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#,
            );
        if let Some(user) = &self.username {
            req = req.basic_auth(user, self.password.as_deref());
        }
        let resp = req.send().await.map_err(reqwest::Error::without_url)?;
        ensure!(
            resp.status().as_u16() == 207 || resp.status().is_success(),
            "WebDAV PROPFIND returned HTTP {}",
            resp.status()
        );
        let body = read_bounded(resp).await?;
        let xml = String::from_utf8_lossy(&body);
        Ok(parse_propfind(&xml))
    }

    pub async fn upload_backup(&self, filename: &str, json_bytes: Vec<u8>) -> Result<()> {
        ensure!(
            !filename.is_empty()
                && !filename.contains('/')
                && !filename.contains('\\')
                && !filename.contains(".."),
            "invalid backup filename"
        );
        ensure!(json_bytes.len() <= MAX_RESPONSE_BYTES, "backup too large");
        let target = self.base.join(filename)?;
        let mut req = self
            .client
            .put(target)
            .header("Content-Type", "application/json")
            .body(json_bytes);
        if let Some(user) = &self.username {
            req = req.basic_auth(user, self.password.as_deref());
        }
        let resp = req.send().await.map_err(reqwest::Error::without_url)?;
        ensure!(
            resp.status().is_success(),
            "WebDAV PUT returned HTTP {}",
            resp.status()
        );
        Ok(())
    }

    pub async fn download_backup(&self, filename: &str) -> Result<String> {
        ensure!(
            !filename.is_empty()
                && !filename.contains('/')
                && !filename.contains('\\')
                && !filename.contains(".."),
            "invalid backup filename"
        );
        let target = self.base.join(filename)?;
        let mut req = self.client.get(target);
        if let Some(user) = &self.username {
            req = req.basic_auth(user, self.password.as_deref());
        }
        let resp = req.send().await.map_err(reqwest::Error::without_url)?;
        ensure!(
            resp.status().is_success(),
            "WebDAV GET returned HTTP {}",
            resp.status()
        );
        let bytes = read_bounded(resp).await?;
        String::from_utf8(bytes).context("backup is not valid UTF-8")
    }
}

async fn read_bounded(mut resp: reqwest::Response) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(reqwest::Error::without_url)? {
        ensure!(
            out.len().saturating_add(chunk.len()) <= MAX_RESPONSE_BYTES,
            "WebDAV response exceeds size limit"
        );
        out.extend_from_slice(&chunk);
    }
    Ok(out)
}

/// Lightweight namespace-agnostic parser for WebDAV `207 Multi-Status` XML.
pub fn parse_propfind(xml: &str) -> Vec<WebDavEntry> {
    let lower = xml.to_ascii_lowercase();
    let mut entries = Vec::new();
    let mut cursor = 0usize;
    while let Some(start_rel) = find_tag(&lower[cursor..], "response>") {
        let block_start = cursor + start_rel;
        let Some(end_rel) = find_close_tag(&lower[block_start..], "response>") else {
            break;
        };
        let block_end = block_start + end_rel;
        let block = &xml[block_start..block_end];
        let block_lower = &lower[block_start..block_end];
        cursor = block_end + 9;

        let Some(href) = extract_element(block, block_lower, "href") else {
            continue;
        };
        let href = href.trim().to_owned();
        let is_collection = block_lower.contains("<collection")
            || block_lower.contains(":collection")
            || href.ends_with('/');
        let name = href
            .trim_end_matches('/')
            .rsplit('/')
            .next()
            .unwrap_or(&href)
            .to_owned();
        if name.is_empty() {
            continue;
        }
        let ext = name
            .rsplit('.')
            .next()
            .unwrap_or_default()
            .to_ascii_lowercase();
        let is_video = !is_collection && VIDEO_EXTS.contains(&ext.as_str());
        entries.push(WebDavEntry {
            href,
            name,
            is_collection,
            is_video,
        });
    }
    entries
}

fn find_tag(lower: &str, name: &str) -> Option<usize> {
    let mut pos = 0usize;
    while let Some(idx) = lower[pos..].find('<') {
        let abs = pos + idx;
        let after = &lower[abs + 1..];
        if !after.starts_with('/') {
            let trimmed = after.split_once(':').map_or(after, |(_, rest)| rest);
            if trimmed.starts_with(name) {
                return Some(abs);
            }
        }
        pos = abs + 1;
    }
    None
}

fn find_close_tag(lower: &str, name: &str) -> Option<usize> {
    let mut pos = 0usize;
    while let Some(idx) = lower[pos..].find("</") {
        let abs = pos + idx;
        let after = &lower[abs + 2..];
        let trimmed = after.split_once(':').map_or(after, |(_, rest)| rest);
        if trimmed.starts_with(name) {
            return Some(abs);
        }
        pos = abs + 2;
    }
    None
}

fn extract_element<'a>(raw: &'a str, lower: &str, tag: &str) -> Option<&'a str> {
    let open = format!("{tag}>");
    let start = find_tag(lower, &open)?;
    let content_start = start + lower[start..].find('>')? + 1;
    let content_end = content_start + find_close_tag(&lower[content_start..], &open)?;
    Some(&raw[content_start..content_end])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_multistatus_propfind_xml() {
        let xml = r#"<?xml version="1.0"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/media/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/media/Sintel.2010.720p.mkv</D:href>
            <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/media/readme.txt</D:href>
            <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat>
          </D:response>
        </D:multistatus>"#;

        let items = parse_propfind(xml);
        assert_eq!(items.len(), 3);
        assert!(items[0].is_collection);
        assert!(!items[0].is_video);
        assert_eq!(items[1].name, "Sintel.2010.720p.mkv");
        assert!(items[1].is_video);
        assert!(!items[2].is_video);
    }

    #[test]
    fn rejects_insecure_remote_webdav_url() {
        assert!(
            WebDavClient::new("http://example.com/dav", None, None, Duration::from_secs(5))
                .is_err()
        );
        assert!(
            WebDavClient::new(
                "https://example.com/dav",
                None,
                None,
                Duration::from_secs(5)
            )
            .is_ok()
        );
        assert!(
            WebDavClient::new(
                "http://127.0.0.1:8080/dav",
                None,
                None,
                Duration::from_secs(5)
            )
            .is_ok()
        );
    }
}
