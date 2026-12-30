use anyhow::Result;
use regex::Regex;
use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Parsed {
    pub title: String,
    pub year: Option<u16>,
    pub season: Option<u16>,
    pub episode: Option<u16>,
    pub quality: Option<String>,
    pub hdr: bool,
}

/// Compile once for the whole scan.
pub struct NameParser {
    series: Regex,
    year: Regex,
    quality: Regex,
    hdr: Regex,
    noise: Regex,
}

impl NameParser {
    pub fn new() -> Result<Self> {
        Ok(Self {
            series: Regex::new(
                r"(?i)(?:^|[ ._\-\[])(?:s(\d{1,3})[ ._-]*e(\d{1,4})|(\d{1,3})x(\d{1,4}))(?:$|[^0-9])",
            )?,
            year: Regex::new(r"(?:[ ._\-(\[])((?:19|20)[0-9]{2})(?:$|[ ._\-)\]])")?,
            quality: Regex::new(r"(?i)\b(2160p|1080p|720p|480p|4k)\b")?,
            hdr: Regex::new(r"(?i)\b(?:hdr(?:10)?|dv|dolby[ .-]?vision)\b")?,
            noise: Regex::new(r"(?i)\b(?:web[ .-]?dl|blu[ .-]?ray|[hx].?26[45]|hevc|av1)\b")?,
        })
    }

    pub fn parse(&self, stem: &str) -> Parsed {
        let cleaned = stem.replace('_', " ");
        let stem = cleaned.as_str();
        let series = self.series.captures(stem);
        let year = self.year.captures(stem);
        let quality = self.quality.find(stem);
        let hdr = self.hdr.find(stem);
        let field = |a, b| {
            series
                .as_ref()
                .and_then(|c| c.get(a).or_else(|| c.get(b)))
                .and_then(|m| m.as_str().parse().ok())
        };
        let cut = [
            series.as_ref().and_then(|c| c.get(0)),
            year.as_ref().and_then(|c| c.get(0)),
            quality,
            hdr,
            self.noise.find(stem),
        ]
        .into_iter()
        .flatten()
        .map(|m| m.start())
        .filter(|&n| n > 0)
        .min()
        .unwrap_or(stem.len());
        let title = stem[..cut]
            .trim_matches([' ', '.', '-', '[', '('])
            .replace('.', " ")
            .split_whitespace()
            .collect::<Vec<_>>()
            .join(" ");
        Parsed {
            title: if title.is_empty() {
                stem.to_owned()
            } else {
                title
            },
            year: year.and_then(|c| c.get(1)?.as_str().parse().ok()),
            season: field(1, 3),
            episode: field(2, 4),
            quality: quality.map(|q| match q.as_str().to_lowercase().as_str() {
                "4k" => "2160p".to_owned(),
                s => s.to_owned(),
            }),
            hdr: hdr.is_some(),
        }
    }
}
