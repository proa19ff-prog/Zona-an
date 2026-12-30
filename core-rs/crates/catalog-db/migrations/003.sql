CREATE TABLE settings(
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE tmdb_cache(
  cache_key TEXT PRIMARY KEY,
  payload_json TEXT NOT NULL,
  cached_at INTEGER NOT NULL
);
CREATE TABLE library_roots(
  path TEXT PRIMARY KEY,
  added_at INTEGER NOT NULL
);
PRAGMA user_version=3;
