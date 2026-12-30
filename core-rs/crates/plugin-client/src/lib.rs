//! Isolated JSON contracts and built-in sources.
#![forbid(unsafe_code)]
mod builtin;
mod client;
pub mod webdav;
use anyhow::{Result, ensure};
use async_trait::async_trait;
pub use builtin::{Library, OpenDemo, builtins};
pub use client::{HttpPlugin, validate};
use serde_json::Value;
pub use webdav::{WebDavClient, WebDavEntry, parse_propfind};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Movie,
    Series,
}
impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Self::Movie => "movie",
            Self::Series => "series",
        }
    }
}
#[derive(Clone, Debug)]
pub enum Request {
    Manifest,
    Catalog {
        kind: Kind,
        search: String,
        genre: String,
        page: u32,
    },
    Meta(Kind, String),
    Streams(Kind, String),
    Subtitles(Kind, String),
}
impl Request {
    pub fn resource(&self) -> &'static str {
        match self {
            Self::Manifest => "manifest",
            Self::Catalog { .. } => "catalog",
            Self::Meta(..) => "meta",
            Self::Streams(..) => "streams",
            Self::Subtitles(..) => "subtitles",
        }
    }
    fn check(&self) -> Result<()> {
        match self {
            Self::Manifest => {}
            Self::Catalog {
                page,
                search,
                genre,
                ..
            } => ensure!(
                *page > 0 && search.len() <= 512 && genre.len() <= 128,
                "invalid query"
            ),
            Self::Meta(_, id) | Self::Streams(_, id) | Self::Subtitles(_, id) => {
                ensure!(
                    !id.is_empty()
                        && id.len() <= 128
                        && id.as_bytes()[0].is_ascii_alphanumeric()
                        && id
                            .bytes()
                            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'-' | b'_')),
                    "invalid media id"
                );
            }
        }
        Ok(())
    }
}

#[async_trait]
pub trait Source: Send + Sync {
    async fn request(&self, request: Request) -> Result<Value>;
}
