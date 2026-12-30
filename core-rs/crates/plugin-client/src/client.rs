use super::{Request, Source};
use anyhow::{Context, Result, bail, ensure};
use async_trait::async_trait;
use reqwest::{
    Client,
    header::{HeaderName, HeaderValue},
};
use serde_json::Value;
use std::{sync::LazyLock, time::Duration};
use url::Url;

const MAX_JSON: usize = 1024 * 1024;
type Schema = Result<jsonschema::Validator, String>;
fn schema(data: &str) -> Schema {
    let spec = serde_json::from_str(data).map_err(|e| e.to_string())?;
    jsonschema::validator_for(&spec).map_err(|e| e.to_string())
}
macro_rules! contract {
    ($name:literal) => {{
        static VALIDATOR: LazyLock<Schema> =
            LazyLock::new(|| schema(include_str!(concat!("../schemas/", $name, ".json"))));
        &*VALIDATOR
    }};
}
fn http(url: &str) -> bool {
    Url::parse(url).is_ok_and(|u| {
        matches!(u.scheme(), "http" | "https")
            && u.has_host()
            && u.username().is_empty()
            && u.password().is_none()
    })
}
pub fn validate(resource: &str, value: &Value) -> Result<()> {
    let check = match resource {
        "manifest" => contract!("manifest"),
        "catalog" => contract!("catalog"),
        "meta" => contract!("meta"),
        "streams" => contract!("streams"),
        "subtitles" => contract!("subtitles"),
        _ => bail!("unknown endpoint"),
    };
    let schema = check
        .as_ref()
        .map_err(|_| anyhow::anyhow!("invalid bundled schema"))?;
    if let Err(err) = schema.validate(value) {
        bail!("invalid {resource} at {}", err.instance_path())
    }
    if resource == "streams" {
        for item in value.as_array().context("stream list")? {
            let source = item["source"].as_str().context("source missing")?;
            match item["kind"].as_str() {
                Some("file") => {
                    ensure!(
                        source
                            .strip_prefix("local:")
                            .and_then(|s| s.parse::<u64>().ok())
                            .is_some_and(|id| id > 0),
                        "invalid file handle"
                    );
                }
                Some("http") => ensure!(http(source), "invalid HTTP source"),
                Some("torrent") => ensure!(
                    http(source) || source.starts_with("magnet:?xt=urn:btih:"),
                    "invalid torrent source"
                ),
                _ => bail!("invalid source kind"),
            }
            if let Some(headers) = item["headers"].as_object() {
                for (key, value) in headers {
                    let key = HeaderName::from_bytes(key.as_bytes()).context("invalid header")?;
                    ensure!(
                        !matches!(
                            key.as_str(),
                            "host"
                                | "range"
                                | "connection"
                                | "content-length"
                                | "transfer-encoding"
                                | "proxy-authorization"
                                | "upgrade"
                                | "te"
                                | "trailer"
                        ),
                        "reserved header"
                    );
                    HeaderValue::from_str(value.as_str().context("invalid header type")?)
                        .context("invalid header value")?;
                }
            }
        }
    }
    Ok(())
}

pub struct HttpPlugin {
    base: Url,
    client: Client,
}
impl HttpPlugin {
    /// The caller explicitly trusts this origin. There is no discovery or automatic registration.
    pub fn new(base: &str, timeout: Duration) -> Result<Self> {
        let base = Url::parse(base)?;
        ensure!(
            base.path() == "/"
                && base.query().is_none()
                && base.fragment().is_none()
                && base.username().is_empty()
                && base.password().is_none()
                && base.has_host()
                && (base.scheme() == "https"
                    || (base.scheme() == "http" && base.host_str() == Some("127.0.0.1"))),
            "expected HTTPS origin or loopback"
        );
        ensure!(
            !timeout.is_zero() && timeout <= Duration::from_secs(30),
            "invalid timeout"
        );
        let client = Client::builder()
            .timeout(timeout)
            .connect_timeout(timeout.min(Duration::from_secs(5)))
            .redirect(reqwest::redirect::Policy::none())
            .no_proxy()
            .build()?;
        Ok(Self { base, client })
    }
}
#[async_trait]
impl Source for HttpPlugin {
    async fn request(&self, request: Request) -> Result<Value> {
        request.check()?;
        let mut url = self.base.clone();
        let resource = request.resource();
        match &request {
            Request::Manifest => url.set_path("/manifest.json"),
            Request::Catalog {
                kind,
                search,
                genre,
                page,
            } => {
                url.set_path(&format!("/catalog/{}", kind.name()));
                url.query_pairs_mut()
                    .append_pair("search", search)
                    .append_pair("genre", genre)
                    .append_pair("page", &page.to_string());
            }
            Request::Meta(kind, id) | Request::Streams(kind, id) | Request::Subtitles(kind, id) => {
                url.path_segments_mut()
                    .map_err(|_| anyhow::anyhow!("invalid plugin origin"))?
                    .extend([resource, kind.name(), id]);
            }
        }
        let mut response = self
            .client
            .get(url)
            .header("Accept", "application/json")
            .send()
            .await
            .map_err(reqwest::Error::without_url)?;
        ensure!(
            response.status() == 200,
            "plugin returned {}",
            response.status()
        );
        ensure!(
            response
                .content_length()
                .is_none_or(|n| n <= MAX_JSON as u64),
            "plugin body too large"
        );
        let mut data = Vec::new();
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(reqwest::Error::without_url)?
        {
            ensure!(
                data.len() + chunk.len() <= MAX_JSON,
                "plugin body too large"
            );
            data.extend_from_slice(&chunk);
        }
        tokio::task::spawn_blocking(move || {
            let value: Value = serde_json::from_slice(&data)?;
            validate(resource, &value)?;
            if resource == "streams" {
                ensure!(
                    !value
                        .as_array()
                        .is_some_and(|items| items.iter().any(|e| e["kind"] == "file")),
                    "external file handles prohibited"
                );
            }
            Ok(value)
        })
        .await?
    }
}
