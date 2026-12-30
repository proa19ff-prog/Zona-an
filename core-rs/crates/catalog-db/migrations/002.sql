CREATE TABLE track_prefs(
  scope_key TEXT PRIMARY KEY,
  audio_lang TEXT,
  audio_studio TEXT,
  subtitle_lang TEXT,
  subtitle_off INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
);
PRAGMA user_version=2;
