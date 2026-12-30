//! Synchronous storage. Run scans and database calls on the blocking pool.
#![forbid(unsafe_code)]
mod names;
pub use names::{NameParser, Parsed};

use anyhow::{Context, Result, ensure};
use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Component, Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use walkdir::WalkDir;

pub fn data_dir(exe: &Path, portable: bool, normal: &Path) -> Result<PathBuf> {
    let dir = exe.parent().context("missing executable directory")?;
    if portable || dir.join("portable.flag").try_exists()? {
        Ok(dir.join("data"))
    } else {
        Ok(normal.to_owned())
    }
}

#[derive(Debug, Serialize)]
pub struct Video {
    pub id: i64,
    pub bytes: i64,
    pub extension: String,
    #[serde(flatten)]
    pub info: Parsed,
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupSnapshot {
    pub version: u32,
    pub playback: Vec<Progress>,
    pub track_prefs: Vec<TrackPref>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Progress {
    pub source: String,
    pub id: String,
    pub position_ms: i64,
    pub duration_ms: Option<i64>,
    pub bookmarked: bool,
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrackPref {
    pub scope_key: String,
    pub audio_lang: Option<String>,
    pub audio_studio: Option<String>,
    pub subtitle_lang: Option<String>,
    pub subtitle_off: bool,
}

#[derive(Clone, Copy)]
pub enum Shelf {
    History,
    Continue,
    Bookmarks,
}

pub struct Catalog(Connection);

impl Catalog {
    pub fn open(dir: &Path) -> Result<Self> {
        fs::create_dir_all(dir)?;
        let mut db = Connection::open(dir.join("library.sqlite3"))?;
        db.busy_timeout(Duration::from_secs(3))?;
        db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;
            PRAGMA cache_size=-2048; PRAGMA wal_autocheckpoint=256; PRAGMA journal_size_limit=4194304;")?;
        let tx = db.transaction()?;
        match tx.pragma_query_value(None, "user_version", |row| row.get::<_, u32>(0))? {
            0 => {
                tx.execute_batch(include_str!("../migrations/001.sql"))?;
                tx.execute_batch(include_str!("../migrations/002.sql"))?;
                tx.execute_batch(include_str!("../migrations/003.sql"))?;
            }
            1 => {
                tx.execute_batch(include_str!("../migrations/002.sql"))?;
                tx.execute_batch(include_str!("../migrations/003.sql"))?;
            }
            2 => tx.execute_batch(include_str!("../migrations/003.sql"))?,
            3 => {}
            v => anyhow::bail!("unsupported database schema {v}"),
        }
        tx.commit()?;
        Ok(Self(db))
    }

    /// The transaction keeps the last successful snapshot intact if a USB drive disappears.
    pub fn scan(&mut self, root: &Path) -> Result<usize> {
        let root = root.canonicalize()?;
        ensure!(root.is_dir(), "not a directory");
        let base = root.to_str().context("invalid UTF-8 in library root")?;
        let parser = NameParser::new()?;
        let tx = self.0.transaction()?;
        tx.execute("UPDATE media SET available=0 WHERE root=?1", [base])?;
        let mut insert=tx.prepare("INSERT INTO media(root,relative,bytes,title,search_title,year,season,episode,quality,hdr)
            VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(root,relative) DO UPDATE SET available=1,bytes=excluded.bytes,
            title=excluded.title,search_title=excluded.search_title,year=excluded.year,season=excluded.season,
            episode=excluded.episode,quality=excluded.quality,hdr=excluded.hdr")?;
        let mut count = 0;
        for result in WalkDir::new(&root)
            .follow_links(false)
            .max_open(8)
            .max_depth(64)
        {
            let item = result?;
            if !item.file_type().is_file() || item.path_is_symlink() {
                continue;
            }
            let path = item.path();
            let ext = path
                .extension()
                .and_then(|s| s.to_str())
                .unwrap_or_default()
                .to_ascii_lowercase();
            if !matches!(ext.as_str(), "mkv" | "mp4" | "avi" | "webm") {
                continue;
            }
            let relative = path.strip_prefix(&root)?;
            let Some(name) = relative.to_str() else {
                continue;
            };
            let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            let info = parser.parse(stem);
            insert.execute(params![
                base,
                name,
                i64::try_from(item.metadata()?.len())?,
                info.title,
                info.title.to_lowercase(),
                info.year,
                info.season,
                info.episode,
                info.quality,
                info.hdr
            ])?;
            count += 1;
        }
        drop(insert);
        tx.commit()?;
        Ok(count)
    }

    pub fn list(&self, search: &str, series: bool, page: u32) -> Result<Vec<Video>> {
        ensure!(page > 0, "page starts at one");
        let sql = format!(
            "{SELECT} WHERE available=1 AND (season IS NOT NULL)=?1 AND instr(search_title,?2)>0
                    ORDER BY search_title,season,episode,id LIMIT 40 OFFSET ?3"
        );
        let mut stmt = self.0.prepare(&sql)?;
        let items = stmt.query_map(
            params![series, search.to_lowercase(), i64::from(page - 1) * 40],
            video,
        )?;
        Ok(items.collect::<rusqlite::Result<_>>()?)
    }

    pub fn video(&self, id: i64) -> Result<Video> {
        Ok(self
            .0
            .query_row(&format!("{SELECT} WHERE available=1 AND id=?"), [id], video)?)
    }

    /// IDs, not user-supplied path fragments, cross the adapter boundary.
    pub fn open_video(&self, id: i64) -> Result<fs::File> {
        let (root, rel): (String, String) = self.0.query_row(
            "SELECT root,relative FROM media WHERE available=1 AND id=?",
            [id],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        let root = Path::new(&root);
        let rel = Path::new(&rel);
        ensure!(
            root.is_absolute() && root.canonicalize()? == root,
            "changed library root"
        );
        let mut path = root.to_owned();
        for part in rel.components() {
            ensure!(
                matches!(part, Component::Normal(_)),
                "invalid relative path"
            );
            path.push(part);
            ensure!(
                !path.symlink_metadata()?.is_symlink(),
                "symlink in library path"
            );
        }
        let real = path.canonicalize()?;
        ensure!(
            real.starts_with(root) && real.is_file(),
            "outside library or not a file"
        );
        let file = fs::File::open(&real)?;
        ensure!(
            file.metadata()?.is_file() && real.canonicalize()? == real,
            "file changed"
        );
        Ok(file)
    }

    pub fn save_position(
        &self,
        source: &str,
        id: &str,
        position_ms: i64,
        duration_ms: Option<i64>,
    ) -> Result<()> {
        ensure!(
            !source.is_empty()
                && !id.is_empty()
                && position_ms >= 0
                && duration_ms.is_none_or(|d| position_ms <= d),
            "invalid progress"
        );
        let now = i64::try_from(SystemTime::now().duration_since(UNIX_EPOCH)?.as_micros())?;
        self.0.execute("INSERT INTO playback(source,media_id,position_ms,duration_ms,watched_at) VALUES(?,?,?,?,?)
            ON CONFLICT(source,media_id) DO UPDATE SET position_ms=excluded.position_ms,
            duration_ms=excluded.duration_ms,watched_at=excluded.watched_at",params![source,id,position_ms,duration_ms,now])?;
        Ok(())
    }

    pub fn bookmark(&self, source: &str, id: &str, saved: bool) -> Result<()> {
        ensure!(!source.is_empty() && !id.is_empty(), "invalid bookmark");
        self.0.execute(
            "INSERT INTO playback(source,media_id,bookmarked) VALUES(?,?,?)
            ON CONFLICT(source,media_id) DO UPDATE SET bookmarked=excluded.bookmarked",
            params![source, id, saved],
        )?;
        Ok(())
    }

    pub fn progress(&self, source: &str, id: &str) -> Result<Option<Progress>> {
        Ok(self
            .0
            .query_row(
                &format!("{HISTORY} WHERE source=? AND media_id=?"),
                params![source, id],
                progress,
            )
            .optional()?)
    }

    pub fn shelf(&self, shelf: Shelf, page: u32) -> Result<Vec<Progress>> {
        ensure!(page > 0, "page starts at one");
        let filter = match shelf {
            Shelf::History => "watched_at IS NOT NULL",
            Shelf::Continue => "position_ms>0 AND (duration_ms IS NULL OR position_ms<duration_ms)",
            Shelf::Bookmarks => "bookmarked=1",
        };
        let mut stmt = self.0.prepare(&format!(
            "{HISTORY} WHERE {filter} ORDER BY watched_at DESC,source,media_id LIMIT 40 OFFSET ?"
        ))?;
        let rows = stmt.query_map([i64::from(page - 1) * 40], progress)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Persist preferred audio language/studio and subtitle choice per series or title.
    pub fn save_track_pref(&self, pref: &TrackPref) -> Result<()> {
        ensure!(
            !pref.scope_key.is_empty() && pref.scope_key.len() <= 256,
            "invalid track pref scope"
        );
        let now = i64::try_from(SystemTime::now().duration_since(UNIX_EPOCH)?.as_micros())?;
        self.0.execute(
            "INSERT INTO track_prefs(scope_key,audio_lang,audio_studio,subtitle_lang,subtitle_off,updated_at)
             VALUES(?,?,?,?,?,?)
             ON CONFLICT(scope_key) DO UPDATE SET
               audio_lang=excluded.audio_lang,
               audio_studio=excluded.audio_studio,
               subtitle_lang=excluded.subtitle_lang,
               subtitle_off=excluded.subtitle_off,
               updated_at=excluded.updated_at",
            params![
                pref.scope_key,
                pref.audio_lang,
                pref.audio_studio,
                pref.subtitle_lang,
                pref.subtitle_off,
                now
            ],
        )?;
        Ok(())
    }

    pub fn track_pref(&self, scope_key: &str) -> Result<Option<TrackPref>> {
        ensure!(
            !scope_key.is_empty() && scope_key.len() <= 256,
            "invalid track pref scope"
        );
        Ok(self
            .0
            .query_row(
                "SELECT scope_key,audio_lang,audio_studio,subtitle_lang,subtitle_off
                 FROM track_prefs WHERE scope_key=?",
                [scope_key],
                |r| {
                    Ok(TrackPref {
                        scope_key: r.get(0)?,
                        audio_lang: r.get(1)?,
                        audio_studio: r.get(2)?,
                        subtitle_lang: r.get(3)?,
                        subtitle_off: r.get(4)?,
                    })
                },
            )
            .optional()?)
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        ensure!(
            !key.is_empty() && key.len() <= 128 && value.len() <= 16_384,
            "invalid setting"
        );
        let now = now_micros()?;
        self.0.execute(
            "INSERT INTO settings(key,value,updated_at) VALUES(?,?,?)
             ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at",
            params![key, value, now],
        )?;
        Ok(())
    }

    pub fn setting(&self, key: &str) -> Result<Option<String>> {
        ensure!(!key.is_empty() && key.len() <= 128, "invalid setting key");
        Ok(self
            .0
            .query_row("SELECT value FROM settings WHERE key=?", [key], |r| {
                r.get(0)
            })
            .optional()?)
    }

    pub fn add_library_root(&self, path: &Path) -> Result<String> {
        let real = path.canonicalize()?;
        ensure!(real.is_dir(), "library root must be a directory");
        let text = real
            .to_str()
            .context("invalid UTF-8 in library root")?
            .to_owned();
        let now = now_micros()?;
        self.0.execute(
            "INSERT INTO library_roots(path,added_at) VALUES(?,?)
             ON CONFLICT(path) DO UPDATE SET added_at=excluded.added_at",
            params![text, now],
        )?;
        Ok(text)
    }

    pub fn remove_library_root(&self, path: &str) -> Result<()> {
        self.0
            .execute("DELETE FROM library_roots WHERE path=?", [path])?;
        self.0
            .execute("UPDATE media SET available=0 WHERE root=?", [path])?;
        Ok(())
    }

    pub fn library_roots(&self) -> Result<Vec<String>> {
        let mut stmt = self
            .0
            .prepare("SELECT path FROM library_roots ORDER BY added_at ASC, path ASC")?;
        let rows = stmt.query_map([], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn cache_tmdb(&self, key: &str, payload_json: &str) -> Result<()> {
        ensure!(
            !key.is_empty() && key.len() <= 256 && payload_json.len() <= 256 * 1024,
            "invalid TMDB cache entry"
        );
        let now = now_secs()?;
        self.0.execute(
            "INSERT INTO tmdb_cache(cache_key,payload_json,cached_at) VALUES(?,?,?)
             ON CONFLICT(cache_key) DO UPDATE SET
               payload_json=excluded.payload_json,
               cached_at=excluded.cached_at",
            params![key, payload_json, now],
        )?;
        Ok(())
    }

    pub fn cached_tmdb(&self, key: &str, max_age_secs: i64) -> Result<Option<String>> {
        ensure!(
            !key.is_empty() && key.len() <= 256,
            "invalid TMDB cache key"
        );
        let cutoff = now_secs()?.saturating_sub(max_age_secs.max(0));
        Ok(self
            .0
            .query_row(
                "SELECT payload_json FROM tmdb_cache WHERE cache_key=? AND cached_at>=?",
                params![key, cutoff],
                |r| r.get(0),
            )
            .optional()?)
    }

    pub fn export_backup(&self) -> Result<BackupSnapshot> {
        let mut pb_stmt = self
            .0
            .prepare(&format!("{HISTORY} ORDER BY source, media_id"))?;
        let playback = pb_stmt
            .query_map([], progress)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut tp_stmt = self.0.prepare(
            "SELECT scope_key,audio_lang,audio_studio,subtitle_lang,subtitle_off
             FROM track_prefs ORDER BY scope_key",
        )?;
        let track_prefs = tp_stmt
            .query_map([], |r| {
                Ok(TrackPref {
                    scope_key: r.get(0)?,
                    audio_lang: r.get(1)?,
                    audio_studio: r.get(2)?,
                    subtitle_lang: r.get(3)?,
                    subtitle_off: r.get(4)?,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(BackupSnapshot {
            version: 1,
            playback,
            track_prefs,
        })
    }

    pub fn import_backup(&mut self, snapshot: &BackupSnapshot) -> Result<usize> {
        ensure!(snapshot.version == 1, "unsupported backup version");
        ensure!(
            snapshot.playback.len() <= 50_000 && snapshot.track_prefs.len() <= 10_000,
            "backup snapshot too large"
        );
        let now = now_micros()?;
        let tx = self.0.transaction()?;
        let mut imported = 0usize;
        for item in &snapshot.playback {
            if item.source.is_empty()
                || item.id.is_empty()
                || item.position_ms < 0
                || item.duration_ms.is_some_and(|d| item.position_ms > d)
            {
                continue;
            }
            tx.execute(
                "INSERT INTO playback(source,media_id,position_ms,duration_ms,watched_at,bookmarked)
                 VALUES(?,?,?,?,?,?)
                 ON CONFLICT(source,media_id) DO UPDATE SET
                   position_ms=excluded.position_ms,
                   duration_ms=excluded.duration_ms,
                   watched_at=COALESCE(playback.watched_at, excluded.watched_at),
                   bookmarked=excluded.bookmarked",
                params![
                    item.source,
                    item.id,
                    item.position_ms,
                    item.duration_ms,
                    now,
                    item.bookmarked
                ],
            )?;
            imported += 1;
        }
        for pref in &snapshot.track_prefs {
            if pref.scope_key.is_empty() || pref.scope_key.len() > 256 {
                continue;
            }
            tx.execute(
                "INSERT INTO track_prefs(scope_key,audio_lang,audio_studio,subtitle_lang,subtitle_off,updated_at)
                 VALUES(?,?,?,?,?,?)
                 ON CONFLICT(scope_key) DO UPDATE SET
                   audio_lang=excluded.audio_lang,
                   audio_studio=excluded.audio_studio,
                   subtitle_lang=excluded.subtitle_lang,
                   subtitle_off=excluded.subtitle_off,
                   updated_at=excluded.updated_at",
                params![
                    pref.scope_key,
                    pref.audio_lang,
                    pref.audio_studio,
                    pref.subtitle_lang,
                    pref.subtitle_off,
                    now
                ],
            )?;
            imported += 1;
        }
        tx.commit()?;
        Ok(imported)
    }
}

fn now_micros() -> Result<i64> {
    Ok(i64::try_from(
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_micros(),
    )?)
}

fn now_secs() -> Result<i64> {
    Ok(i64::try_from(
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs(),
    )?)
}

const SELECT: &str = "SELECT id,bytes,title,year,season,episode,quality,hdr,relative FROM media";
const HISTORY: &str = "SELECT source,media_id,position_ms,duration_ms,bookmarked FROM playback";

fn video(r: &rusqlite::Row<'_>) -> rusqlite::Result<Video> {
    let path: String = r.get(8)?;
    let extension = path
        .rsplit('.')
        .next()
        .unwrap_or_default()
        .to_ascii_lowercase();
    Ok(Video {
        id: r.get(0)?,
        bytes: r.get(1)?,
        extension,
        info: Parsed {
            title: r.get(2)?,
            year: r.get(3)?,
            season: r.get(4)?,
            episode: r.get(5)?,
            quality: r.get(6)?,
            hdr: r.get(7)?,
        },
    })
}
fn progress(r: &rusqlite::Row<'_>) -> rusqlite::Result<Progress> {
    Ok(Progress {
        source: r.get(0)?,
        id: r.get(1)?,
        position_ms: r.get(2)?,
        duration_ms: r.get(3)?,
        bookmarked: r.get(4)?,
    })
}
