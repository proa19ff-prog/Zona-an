use anyhow::{Context, Result};
use axum::{
    Router,
    http::{StatusCode, Uri},
    response::{IntoResponse, Response},
};
use catalog_db::Catalog;
use plugin_client::{HttpPlugin, Kind, Library, Request, Source, builtins, validate};
use serde_json::{Value, json};
use std::time::Duration;

#[test]
fn schemas_permit_extensions_but_reject_unsafe_input() -> Result<()> {
    let manifest = json!({"name":"Example","id":"safe","version":"1","types":["movie"],"capabilities":["catalog"],"extra":1});
    validate("manifest", &manifest)?;
    assert!(validate("manifest", &json!({"id":"bad"})).is_err());
    let ok = json!([{"source":"https://example.invalid/x","kind":"http","audio_tracks":[],"seeds":85,"headers":{"X-Lang":"en"}}]);
    validate("streams", &ok)?;
    for item in [
        json!({"source":"http://example.invalid","kind":"script"}),
        json!({"source":"file:///bad","kind":"http"}),
        json!({"source":"../test","kind":"file"}),
        json!({"source":"https://example.invalid","kind":"http","headers":{"Host":"other"}}),
        json!({"source":"https://example.invalid","kind":"http","headers":{"X":"\n"}}),
        json!({"source":"https://example.invalid","kind":"http","size_bytes":-1}),
    ] {
        assert!(validate("streams", &json!([item])).is_err())
    }
    assert!(
        validate(
            "meta",
            &json!({"id":"a","title":"A","type":"movie","rating":20})
        )
        .is_err()
    );
    assert!(
        validate(
            "subtitles",
            &json!([{"url":"file:///path","lang":"en","label":"A","format":"srt"}])
        )
        .is_err()
    );
    Ok(())
}

fn query(search: &str) -> Request {
    Request::Catalog {
        kind: Kind::Movie,
        search: search.into(),
        genre: String::new(),
        page: 1,
    }
}
#[tokio::test]
async fn exactly_two_builtins_conform() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    std::fs::write(tmp.path().join("Demo (2010) 1080p HDR.mp4"), b"movie")?;
    let library = Library::new(Catalog::open(tmp.path())?);
    library.scan(tmp.path()).await?;
    let adapters = builtins(library.clone());
    assert_eq!(adapters.len(), 2);
    for (name, src) in adapters {
        let manifest = src.request(Request::Manifest).await?;
        validate("manifest", &manifest)?;
        assert_eq!(manifest["id"], name);
        let entries = src.request(query("")).await?;
        validate("catalog", &entries)?;
        assert_eq!(
            entries.as_array().context("missing catalog")?.len(),
            if name == "open-demo" { 2 } else { 1 }
        );
        for item in entries.as_array().context("catalog")? {
            let id = item["id"].as_str().context("missing id")?;
            if name == "local-library" {
                assert_eq!(item["quality"], "1080p");
                assert_eq!(item["hdr"], true);
            } else if id == "big-buck-bunny" {
                assert_eq!(item["qualities"], json!(["360p", "180p"]));
            }
            for req in [
                Request::Meta(Kind::Movie, id.into()),
                Request::Streams(Kind::Movie, id.into()),
                Request::Subtitles(Kind::Movie, id.into()),
            ] {
                let resource = req.resource();
                let result = src.request(req).await?;
                validate(resource, &result)?;
                if name == "local-library" && resource == "streams" {
                    let handle = result[0]["source"].as_str().context("handle")?;
                    assert_eq!(library.open(handle).await?.metadata()?.len(), 5);
                }
            }
        }
        assert!(
            src.request(Request::Streams(Kind::Movie, "../file".into()))
                .await
                .is_err()
        );
    }
    Ok(())
}

async fn mock(uri: Uri) -> Response {
    let value = match uri.path() {
        "/manifest.json" => {
            json!({"id":"mock","name":"Mock","version":"1","types":["movie"],"capabilities":[]})
        }
        "/catalog/movie" if uri.query() == Some("search=foo+%26+bar&genre=&page=1") => json!([]),
        "/meta/movie/id" => json!({"type":"movie","id":"id","title":"Title"}),
        "/streams/movie/id" => json!([{"kind":"http","source":"https://example.invalid"}]),
        "/subtitles/movie/id" => json!([]),
        "/streams/movie/bad" => json!([{"kind":"file","source":"local:3"}]),
        "/meta/movie/oversize" => return " ".repeat(1_048_577).into_response(),
        "/meta/movie/slow" => {
            tokio::time::sleep(Duration::from_secs(2)).await;
            json!({})
        }
        "/meta/movie/redirect" => {
            return (StatusCode::FOUND, [("location", "/meta/movie/id")]).into_response();
        }
        "/meta/movie/wrong" => Value::Null,
        _ => return StatusCode::NOT_FOUND.into_response(),
    };
    (StatusCode::OK, value.to_string()).into_response()
}
#[tokio::test]
async fn contract_routes_and_failure_isolation() -> Result<()> {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let url = format!("http://{}", listener.local_addr()?);
    let server =
        tokio::spawn(async move { axum::serve(listener, Router::new().fallback(mock)).await });
    let client = HttpPlugin::new(&url, Duration::from_secs(1))?;
    assert!(HttpPlugin::new("http://example.invalid", Duration::from_secs(1)).is_err());
    for req in [
        Request::Manifest,
        query("foo & bar"),
        Request::Meta(Kind::Movie, "id".into()),
        Request::Streams(Kind::Movie, "id".into()),
        Request::Subtitles(Kind::Movie, "id".into()),
    ] {
        client.request(req).await?;
    }
    for key in [
        "../other", "%2f", "missing", "wrong", "oversize", "redirect",
    ] {
        assert!(
            client
                .request(Request::Meta(Kind::Movie, key.into()))
                .await
                .is_err()
        );
    }
    assert!(
        client
            .request(Request::Streams(Kind::Movie, "bad".into()))
            .await
            .is_err()
    );
    let slow = HttpPlugin::new(&url, Duration::from_millis(100))?;
    assert!(
        slow.request(Request::Meta(Kind::Movie, "slow".into()))
            .await
            .is_err()
    );
    assert_eq!(client.request(Request::Manifest).await?["id"], "mock");
    server.abort();
    Ok(())
}
