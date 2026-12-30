use anyhow::Result;
use catalog_db::{Catalog, NameParser, Shelf, TrackPref, data_dir};
use std::fs;
use tempfile::tempdir;
#[test]
fn series_names_and_quality() -> Result<()> {
    let parser = NameParser::new()?;
    let info = parser.parse("Дальний.Свет.S02E007.1080p.HDR10.WEB-DL");
    assert_eq!(info.title, "Дальний Свет");
    assert_eq!((info.season, info.episode), (Some(2), Some(7)));
    assert_eq!(info.quality.as_deref(), Some("1080p"));
    assert!(info.hdr);
    let other = parser.parse("Library_Show_3x12_720p");
    assert_eq!((other.season, other.episode), (Some(3), Some(12)));
    let film = parser.parse("Sintel (2010) 4K");
    assert_eq!((film.year, film.episode), (Some(2010), None));
    assert_eq!(film.title, "Sintel");
    assert_eq!(parser.parse("A 1920x1080").season, None);
    Ok(())
}
#[test]
fn rescan_is_stable_and_search_is_literal() -> Result<()> {
    let tmp = tempdir()?;
    let root = tmp.path().join("films");
    fs::create_dir_all(root.join("series"))?;
    fs::write(root.join("Река.2019.MKV"), b"movie")?;
    fs::write(root.join("series/show.S01E01.webm"), b"episode")?;
    fs::write(root.join("not-a-movie.txt"), b"skip")?;
    let mut db = Catalog::open(tmp.path())?;
    assert_eq!(db.scan(&root)?, 2);
    let video = db.list("реКА", false, 1)?.remove(0);
    assert_eq!(video.info.year, Some(2019));
    assert_eq!(db.list("", true, 1)?.len(), 1);
    assert!(db.list("%", false, 1)?.is_empty());
    assert_eq!(db.open_video(video.id)?.metadata()?.len(), 5);
    assert!(db.open_video(i64::MAX).is_err());
    db.scan(&root)?;
    assert_eq!(db.list("", false, 1)?[0].id, video.id);
    fs::remove_file(root.join("Река.2019.MKV"))?;
    assert_eq!(db.scan(&root)?, 1);
    assert!(db.video(video.id).is_err());
    Ok(())
}
#[test]
fn history_and_bookmarks_survive_reopen() -> Result<()> {
    let dir = tempdir()?;
    let db = Catalog::open(dir.path())?;
    db.bookmark("local-library", "5", true)?;
    db.save_position("local-library", "5", 12345678901, Some(12345678902))?;
    db.save_position("open-demo", "5", 1000, Some(1000))?;
    assert!(db.save_position("a", "b", 101, Some(100)).is_err());
    drop(db);
    let db = Catalog::open(dir.path())?;
    let resume = db.shelf(Shelf::Continue, 1)?;
    assert_eq!(resume.len(), 1);
    assert!(resume[0].bookmarked);
    assert_eq!(resume[0].position_ms, 12345678901);
    assert_eq!(db.shelf(Shelf::History, 1)?.len(), 2);
    db.bookmark("local-library", "5", false)?;
    assert!(db.shelf(Shelf::Bookmarks, 1)?.is_empty());
    Ok(())
}
#[test]
fn database_path_cannot_escape() -> Result<()> {
    let tmp = tempdir()?;
    let db = Catalog::open(tmp.path())?;
    let conn = rusqlite::Connection::open(tmp.path().join("library.sqlite3"))?;
    let mode: String = conn.query_row("PRAGMA journal_mode", [], |r| r.get(0))?;
    assert_eq!(mode, "wal");
    conn.execute("INSERT INTO media(root,relative,bytes,title,search_title,hdr) VALUES(?,'../bad',1,'x','x',0)",[tmp.path().canonicalize()?.to_string_lossy()])?;
    assert!(db.open_video(1).is_err());
    Ok(())
}
#[test]
fn portable_is_relative_to_executable() -> Result<()> {
    let tmp = tempdir()?;
    let exe = tmp.path().join("runner");
    let other = tmp.path().join("normal");
    let data = tmp.path().join("data");
    assert_eq!(data_dir(&exe, false, &other)?, other);
    assert_eq!(data_dir(&exe, true, &other)?, data);
    fs::write(tmp.path().join("portable.flag"), [])?;
    assert_eq!(data_dir(&exe, false, &other)?, data);
    Ok(())
}
#[test]
fn track_prefs_migrate_from_v1_and_persist() -> Result<()> {
    let tmp = tempdir()?;
    let db_path = tmp.path().join("library.sqlite3");
    let conn = rusqlite::Connection::open(&db_path)?;
    conn.execute_batch(include_str!("../migrations/001.sql"))?;
    drop(conn);

    let db = Catalog::open(tmp.path())?;
    assert_eq!(db.track_pref("series:demo")?, None);
    let pref = TrackPref {
        scope_key: "series:demo".into(),
        audio_lang: Some("ru".into()),
        audio_studio: Some("LostFilm".into()),
        subtitle_lang: Some("en".into()),
        subtitle_off: false,
    };
    db.save_track_pref(&pref)?;
    drop(db);

    let db = Catalog::open(tmp.path())?;
    assert_eq!(db.track_pref("series:demo")?, Some(pref));
    assert!(db.track_pref("").is_err());
    Ok(())
}
#[test]
fn settings_roots_tmdb_cache_and_backup_roundtrip() -> Result<()> {
    let tmp = tempdir()?;
    let media_dir = tmp.path().join("movies");
    fs::create_dir_all(&media_dir)?;
    let db = Catalog::open(tmp.path())?;
    db.set_setting("theme", "oled")?;
    assert_eq!(db.setting("theme")?.as_deref(), Some("oled"));

    let saved_root = db.add_library_root(&media_dir)?;
    assert_eq!(db.library_roots()?, vec![saved_root.clone()]);
    db.remove_library_root(&saved_root)?;
    assert!(db.library_roots()?.is_empty());

    db.cache_tmdb("movie:1", r#"{"title":"Sintel"}"#)?;
    assert_eq!(
        db.cached_tmdb("movie:1", 3600)?.as_deref(),
        Some(r#"{"title":"Sintel"}"#)
    );

    db.save_position("open-demo", "sintel", 5000, Some(60000))?;
    db.bookmark("open-demo", "sintel", true)?;
    db.save_track_pref(&TrackPref {
        scope_key: "open-demo:sintel".into(),
        audio_lang: Some("en".into()),
        audio_studio: None,
        subtitle_lang: Some("ru".into()),
        subtitle_off: false,
    })?;
    let snapshot = db.export_backup()?;
    drop(db);

    let tmp2 = tempdir()?;
    let mut restored = Catalog::open(tmp2.path())?;
    let count = restored.import_backup(&snapshot)?;
    assert_eq!(count, 2);
    assert_eq!(
        restored
            .progress("open-demo", "sintel")?
            .map(|p| p.position_ms),
        Some(5000)
    );
    assert_eq!(
        restored
            .track_pref("open-demo:sintel")?
            .and_then(|p| p.subtitle_lang),
        Some("ru".into())
    );
    Ok(())
}
