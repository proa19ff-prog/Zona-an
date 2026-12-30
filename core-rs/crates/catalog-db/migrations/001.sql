CREATE TABLE media(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  root TEXT NOT NULL, relative TEXT NOT NULL, bytes INTEGER NOT NULL CHECK(bytes >= 0),
  title TEXT NOT NULL, search_title TEXT NOT NULL, year INTEGER, season INTEGER, episode INTEGER,
  quality TEXT, hdr INTEGER NOT NULL, available INTEGER NOT NULL DEFAULT 1,
  UNIQUE(root,relative)
);
CREATE INDEX media_title ON media(available,search_title,season,episode,id);
CREATE TABLE playback(
  source TEXT NOT NULL, media_id TEXT NOT NULL,
  position_ms INTEGER NOT NULL DEFAULT 0 CHECK(position_ms >= 0),
  duration_ms INTEGER CHECK(duration_ms IS NULL OR duration_ms >= position_ms),
  watched_at INTEGER, bookmarked INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(source,media_id)
);
CREATE INDEX recent ON playback(watched_at DESC);
CREATE INDEX saved ON playback(bookmarked,watched_at DESC);
PRAGMA user_version=1;
