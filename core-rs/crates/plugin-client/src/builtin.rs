use super::{Kind, Request, Source};
use anyhow::{Context, Result, bail, ensure};
use async_trait::async_trait;
use catalog_db::{Catalog, Video};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    path::Path,
    sync::{Arc, Mutex},
};

#[derive(Clone)]
pub struct Library(Arc<Mutex<Catalog>>);
impl Library {
    pub fn new(db: Catalog) -> Self {
        Self(Arc::new(Mutex::new(db)))
    }
    pub async fn run<T: Send + 'static>(
        &self,
        op: impl FnOnce(&mut Catalog) -> Result<T> + Send + 'static,
    ) -> Result<T> {
        let db = self.0.clone();
        tokio::task::spawn_blocking(move || {
            let mut catalog = db
                .lock()
                .map_err(|_| anyhow::anyhow!("database unavailable"))?;
            op(&mut catalog)
        })
        .await?
    }
    pub async fn scan(&self, path: &Path) -> Result<usize> {
        let root = path.to_owned();
        self.run(move |db| db.scan(&root)).await
    }
    pub async fn open(&self, key: &str) -> Result<std::fs::File> {
        let id = key
            .strip_prefix("local:")
            .context("local handle required")?
            .parse()?;
        self.run(move |db| db.open_video(id)).await
    }
}
fn local_meta(v: &Video) -> Value {
    let mut meta = json!({"id":v.id.to_string(),"type":if v.info.season.is_some(){"series"}else{"movie"},"title":v.info.title});
    if let Some(year) = v.info.year {
        meta["year"] = year.into()
    }
    if let Some(quality) = &v.info.quality {
        meta["quality"] = json!(quality);
    }
    meta["hdr"] = json!(v.info.hdr);
    if let (Some(s), Some(e)) = (v.info.season, v.info.episode) {
        meta["season"] = s.into();
        meta["episode"] = e.into()
    }
    meta
}
fn manifest(id: &str, title: &str, types: &[&str]) -> Value {
    json!({"id":id,"name":title,"version":"1.0.0","types":types,"capabilities":["catalog","meta","streams","subtitles"],"auth":{"required":false},"headers_hint":[]})
}
#[async_trait]
impl Source for Library {
    async fn request(&self, req: Request) -> Result<Value> {
        req.check()?;
        self.run(move|db|{
            match &req{
                Request::Manifest=>Ok(manifest("local-library","Локальная библиотека",&["movie","series"])),
                Request::Catalog{kind,search,genre,page}=>{
                    if !genre.is_empty(){return Ok(json!([]))}
                    let rows=db.list(search,*kind==Kind::Series,*page)?;
                    Ok(Value::Array(rows.iter().map(local_meta).collect()))
                }
                Request::Meta(kind,id)|Request::Streams(kind,id)|Request::Subtitles(kind,id)=>{
                    let row=db.video(id.parse()?)?;
                    ensure!((*kind==Kind::Series)==row.info.season.is_some(),"type mismatch");
                    match req{
                        Request::Meta(..)=>Ok(local_meta(&row)),
                        Request::Streams(..)=>Ok(json!([{"kind":"file","source":format!("local:{}",row.id),"quality":row.info.quality.as_deref().unwrap_or("unknown"),"hdr":row.info.hdr,"audio_langs":[],"size_bytes":row.bytes,"extension":row.extension}])),
                        _=>Ok(json!([]))
                    }
                }
            }
        }).await
    }
}

/// Fixed Blender entries. Never scrape or discover URLs at runtime.
pub struct OpenDemo;
fn films() -> [Value; 2] {
    [
        json!({"id":"big-buck-bunny","type":"movie","title":"Big Buck Bunny","year":2008,
            "description":"Большой кролик придумывает, как проучить троих лесных хулиганов.",
            "genres":["animation","comedy"],"official_url":"https://peach.blender.org/about/",
            "attribution":"© 2008 Blender Foundation / www.bigbuckbunny.org","license":"CC BY 3.0"}),
        json!({"id":"sintel","type":"movie","title":"Sintel","year":2010,
            "description":"Девушка отправляется на поиски пропавшего дракона, которого когда-то спасла.",
            "genres":["animation","fantasy"],"official_url":"https://durian.blender.org/about/",
            "attribution":"© 2010 Blender Foundation / durian.blender.org","license":"CC BY 3.0"}),
    ].map(|mut item| {
        let variants = streams(item["id"].as_str().unwrap_or_default());
        item["quality"] = variants[0]["quality"].clone();
        item["qualities"] = variants.as_array().into_iter().flatten()
            .map(|s| s["quality"].clone()).collect::<Value>();
        item
    })
}
/// Only STORE members with verified offsets. No extraction or arbitrary ZIP paths.
fn streams(id: &str) -> Value {
    if id == "sintel" {
        json!([{"kind":"http","source":"https://download.blender.org/durian/movies/Sintel.2010.720p.mkv.zip",
            "byte_offset":78,"size_bytes":681285280,"extension":"mkv","quality":"720p","codec":"h264","hdr":false,"audio_langs":["en"]}])
    } else {
        json!([
            {"kind":"http","source":"https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_640x360.m4v.zip",
            "byte_offset":82,"size_bytes":121283919,"extension":"m4v","quality":"360p","codec":"h264","hdr":false,"audio_langs":[]},
            {"kind":"http","source":"https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_320x180.mp4.zip",
            "byte_offset":82,"size_bytes":64657027,"extension":"mp4","quality":"180p","codec":"unknown","hdr":false,"audio_langs":[]}
        ])
    }
}
#[async_trait]
impl Source for OpenDemo {
    async fn request(&self, req: Request) -> Result<Value> {
        req.check()?;
        match &req {
            Request::Manifest => Ok(manifest("open-demo", "Blender Open Movies", &["movie"])),
            Request::Catalog {
                kind,
                search,
                genre,
                page,
            } => {
                if *kind != Kind::Movie || *page != 1 {
                    return Ok(json!([]));
                }
                let q = search.to_lowercase();
                Ok(Value::Array(
                    films()
                        .into_iter()
                        .filter(|v| {
                            v["title"]
                                .as_str()
                                .is_some_and(|s| s.to_lowercase().contains(&q))
                                && (genre.is_empty()
                                    || v["genres"]
                                        .as_array()
                                        .is_some_and(|gs| gs.iter().any(|g| g == genre)))
                        })
                        .collect(),
                ))
            }
            Request::Meta(kind, id) | Request::Streams(kind, id) | Request::Subtitles(kind, id) => {
                let Some(meta) = films()
                    .into_iter()
                    .find(|m| m["id"] == *id && *kind == Kind::Movie)
                else {
                    bail!("unknown demo title")
                };
                match req {
                    Request::Meta(..) => Ok(meta),
                    Request::Streams(..) => Ok(streams(id)),
                    _ => Ok(json!([])),
                }
            }
        }
    }
}

pub fn builtins(library: Library) -> BTreeMap<&'static str, Arc<dyn Source>> {
    let mut sources: BTreeMap<&'static str, Arc<dyn Source>> = BTreeMap::new();
    sources.insert("local-library", Arc::new(library));
    sources.insert("open-demo", Arc::new(OpenDemo));
    sources
}
