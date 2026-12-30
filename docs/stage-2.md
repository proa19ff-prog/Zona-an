# Этап 2. C-FFI мост, плеер, «режим тапка» и Android-сервис

На этапе 2 графическое приложение Flutter напрямую загружает Rust-ядро `core-api` через версионированный C ABI (`dart:ffi`) и запускает реальное воспроизведение через `media_kit` / `libmpv` без передачи видеокадров через Dart Canvas или Base64.

## Что реализовано

### 1. Rust-фасад и C-FFI (`core-rs/crates/core-api`)
- [`core-rs/crates/core-api/src/engine.rs`](../core-rs/crates/core-api/src/engine.rs) — безопасный `CoreEngine` (`#![forbid(unsafe_code)]`), владеющий Tokio runtime (`worker_threads = 2`), SQLite-каталогом (`Library`), источниками (`local-library`, `open-demo`) и единственной активной сессией `Proxy` на `127.0.0.1:0`.
- [`core-rs/crates/core-api/src/ffi.rs`](../core-rs/crates/core-api/src/ffi.rs) — изолированный C ABI (`zonan_core_abi_version`, `zonan_core_create`, `zonan_core_destroy`, `zonan_core_call_json`, `zonan_core_string_free`) с проверкой указателей и UTF-8, без `unwrap()`/`expect()`.
- [`core-rs/include/zonan_core.h`](../core-rs/include/zonan_core.h) — заголовочный файл C ABI для iOS/tvOS.
- Команды JSON-протокола: `ping`, `list_sources`, `catalog`, `meta`, `streams`, `subtitles`, `scan`, `save_progress`, `get_progress`, `set_bookmark`, `shelf`, `save_track_pref`, `get_track_pref`, `open_session` (`local`, `http_window`, `torrent`), `stop_session`, `session_status`.

### 2. Миграция БД для выбора дорожек (`core-rs/crates/catalog-db`)
- [`migrations/002.sql`](../core-rs/crates/catalog-db/migrations/002.sql) — таблица `track_prefs` для запоминания языка, студии озвучки и настроек субтитров на сериал/тайтл.
- Миграция поддерживает обновление с `user_version = 1` до `user_version = 2` и чистую инициализацию с `0`.

### 3. Dart-мост, `PlayerBackend` и профили железа (`app/lib/`)
- [`app/lib/core/core_bridge.dart`](../app/lib/core/core_bridge.dart) — клиент C-FFI на чистом `dart:ffi` без дополнительных зависимостей (`pubspec.lock` не изменён). Загружает `core_api.dll` (Windows), `libcore_api.so` (Android/Linux), `libcore_api.dylib` (macOS) или `DynamicLibrary.process()` (iOS/tvOS).
- [`app/lib/player/playback_profile.dart`](../app/lib/player/playback_profile.dart) — профили `Баланс`, `Режим тапка` (Potato) и `Качество`:
  - `Режим тапка`: `bilinear`, без `deband` и апскейл-фильтров, `demuxer-max-bytes=24MiB`, `demuxer-max-back-bytes=8MiB`, `vd-lavc-skiploopfilter=nonref`, `af=""` (нормализация выкл.), 25 пиров, кэш 256 МиБ, без предзагрузки.
  - На Android используется `hwdec=mediacodec` / `mediacodec-copy`.
- [`app/lib/player/player_backend.dart`](../app/lib/player/player_backend.dart) — интерфейс `PlayerBackend`, модели дорожек/глав/стиля субтитров и точка расширения `WhisperHook` (без встроенных моделей).
- [`app/lib/player/media_kit_backend.dart`](../app/lib/player/media_kit_backend.dart) — реализация на `media_kit` + `libmpv` с применением профилей, стилей и задержки субтитров.
- [`app/lib/player/track_selector.dart`](../app/lib/player/track_selector.dart) — детерминированный автовыбор аудио и субтитров (сохранённый выбор сериала → язык+студия → язык с алиасами ISO 639-1/639-2 → студия → default).
- [`app/lib/player/player_screen.dart`](../app/lib/player/player_screen.dart) — экран плеера без `BackdropFilter`/blur: горячие клавиши (`Space`/`K`, `←`/`→`/`J`/`L`, `↑`/`↓`, `M`, `[`/`]`, `A`, `S`, `P`, `Esc`), ТВ D-pad, автосохранение позиции каждые 10 секунд и при выходе, диалог стиля и задержки субтитров, переключение профиля «Режим тапка», кнопки внешнего плеера и PiP на Android.
- [`app/lib/main.dart`](../app/lib/main.dart) — лёгкий стартовый экран с загрузкой `core-api`, переключением профиля, открытием локального файла/URL и запуском встроенного каталога Blender Open Movies через Rust Range-прокси.

### 4. Android ForegroundService и Intent (`app/android/app/`)
- [`PlaybackService.kt`](../app/android/app/src/main/kotlin/org/zonan/zonan/PlaybackService.kt) — ForegroundService (`dataSync`) с постоянным уведомлением и кнопкой «Стоп», удерживает `PARTIAL_WAKE_LOCK` и `WifiLock` только на время активной сессии и освобождает их при остановке.
- [`MainActivity.kt`](../app/android/app/src/main/kotlin/org/zonan/zonan/MainActivity.kt) — `MethodChannel("org.zonan.zonan/platform")` для управления сервисом, `FLAG_KEEP_SCREEN_ON`, PiP и «Открыть во внешнем плеере» (`ACTION_VIEW` Intent).
- [`AndroidManifest.xml`](../app/android/app/src/main/AndroidManifest.xml) — разрешения `INTERNET`, `WAKE_LOCK`, `ACCESS_WIFI_STATE`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC`, `POST_NOTIFICATIONS`, `supportsPictureInPicture="true"` и `<queries>` для видео-интентов.
- [`tools/android-core.ps1`](../tools/android-core.ps1) — сборка и копирование `libcore_api.so` в `app/android/app/src/main/jniLibs/` (игнорируется Git).
- [`app/windows/CMakeLists.txt`](../app/windows/CMakeLists.txt) — автоматическая упаковка `core_api.dll` в Windows Release-бандл.

## Результаты проверок

- **Rust**: `cargo fmt --all --check`, `cargo clippy --offline --workspace --all-features --all-targets -- -D warnings` и **27 из 27** тестов прошли (включая миграцию `track_prefs` v1→v2, сквозной тест `CoreEngine` с Range-прокси HEAD/206/shutdown и тест C-FFI с проверкой null/ошибок).
- **Flutter**: `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub` (0 проблем) и **10 из 10** тестов прошли (`playback_profile_test`, `track_selector_test`, `shell_test` для phone/desktop/TV + горячие клавиши и автовыбор аудио).
- **Windows x64 Release**: собраны `core_api.dll` (9,06 МиБ) и `zonan.exe` с автоматической упаковкой `core_api.dll` в `app/build/windows/x64/runner/Release/`. Smoke-тест `./tools/windows-smoke.ps1`:
  - `WindowHandleMs`: **265 мс**
  - `WorkingSetMiB`: **107,8 МиБ**
  - `PrivateMiB`: **171,4 МиБ**
  - `CpuPercent`: **0%**
  - `TcpSockets` / `UdpSockets`: **0 / 0**
  - `ExitCode`: **0**
- **Android ARMv7 / ARM64 Release APK** (с упакованной `libcore_api.so` и проверкой `tools/check_android.py --apk-only`, включая `zipalign -P 16` и ELF-выравнивание 16 КиБ на `arm64-v8a`):
  - `app-armeabi-v7a-mobile-release.apk` — **33,1 МиБ** (`OK`)
  - `app-arm64-v8a-mobile-release.apk` — **39,4 МиБ** (`OK`)
  - `app-armeabi-v7a-tv-release.apk` — **33,1 МиБ** (`OK`)
  - `app-arm64-v8a-tv-release.apk` — **39,4 МиБ** (`OK`)

## Ограничения перед этапом 3

- `rustls-platform-verifier` на Android требует подключения Kotlin-компонента `rustls-platform-verifier-android` в Gradle и вызова инициализации JVM для прямых HTTPS-запросов `reqwest` с реальных Android-устройств (проверить вживую на устройстве).
- На физическом Android TV / смартфоне запуск, аппаратное декодирование `hwdec=mediacodec`, уведомление `PlaybackService`, PiP и `ACTION_VIEW` Intent ещё не тестировались.
- Полноценный интерфейс каталога, карточки тайтлов, TMDB, темы и кэш постеров WebP относятся к **этапу 3**.
