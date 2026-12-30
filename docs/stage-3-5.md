# Этапы 3–5. Адаптивный UI, упаковка CI/CD и дополнительные модули

Завершены все оставшиеся этапы проекта: адаптивные оболочки Desktop / Mobile / 10-foot TV, единая карточка тайтла, TMDB с SQLite-кэшем, светлая/тёмная/OLED темы, LRU-кэш постеров, пакеты и проверка чистоты релизов, а также WebDAV, Watch Party (WebSocket RFC 6455), LAN-пульт с 6-значным PIN, пропуск глав и нормализация звука.

## Этап 3 — Адаптивный интерфейс и каталог

- [`app/lib/ui/theme.dart`](../app/lib/ui/theme.dart) — темы `Тёмная`, `OLED` (`#000000`) и `Светлая` без `BackdropFilter`/blur и тяжёлых теней + `TvFocusFrame` с контрастной рамкой фокуса для ТВ-пульта.
- [`app/lib/ui/poster_cache.dart`](../app/lib/ui/poster_cache.dart) — дисковый LRU-кэш постеров WebP (`240–320 px`, настраиваемый лимит по умолчанию 64 МиБ).
- [`app/lib/state/app_controller.dart`](../app/lib/state/app_controller.dart) — единый `ChangeNotifier` состояния каталога, фильтров качества/HDR, полок (`Продолжить`, `Закладки`, `История`), настроек, TMDB-ключа, WebDAV и LAN-пульта.
- [`app/lib/ui/catalog_views.dart`](../app/lib/ui/catalog_views.dart) — ленивая виртуализированная сетка `SliverGrid`, поиск, фильтры `2160p`/`1080p`/`720p`/`360p`/`HDR` и полки.
- [`app/lib/ui/title_card_screen.dart`](../app/lib/ui/title_card_screen.dart) — карточка тайтла с выбором потока, закладкой, описанием, атрибуцией и кнопкой «Открыть официально».
- [`app/lib/ui/settings_screen.dart`](../app/lib/ui/settings_screen.dart) — все настройки: тема, профиль («Режим тапка»), нормализация звука, приоритет языка и студии, локальные папки, TMDB API, внешний Whisper CLI/endpoint, WebDAV-бэкап, LAN-пульт, portable-режим и очистка кэша.
- Оболочки: [`desktop_shell.dart`](../app/lib/desktop/desktop_shell.dart) (боковой `NavigationRail`), [`mobile_shell.dart`](../app/lib/mobile/mobile_shell.dart) (нижний `NavigationBar` + жесты громкости в плеере), [`tv_shell.dart`](../app/lib/tv/tv_shell.dart) (10-foot UI с безопасными отступами 48 px и `OrderedTraversalPolicy`).
- [`core-rs/crates/catalog-db/migrations/003.sql`](../core-rs/crates/catalog-db/migrations/003.sql) — таблицы `settings`, `tmdb_cache` и `library_roots`, плюс `export_backup`/`import_backup`.

## Этап 4 — CI/CD, упаковка и чистота релиза

- [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) — добавлена автоматическая проверка чистоты релиза и упаковка `libcore_api.so` в Android `jniLibs/`.
- [`tools/check_release_hygiene.py`](../tools/check_release_hygiene.py) — проверка отсутствия секретов, телеметрии/рекламы, `unwrap()`/`expect()` в рабочем коде Rust и наличия всех символов C ABI в `core-rs/include/zonan_core.h`.
- Упаковочные артефакты: [`packaging/flatpak/org.zonan.Zonan.yml`](../packaging/flatpak/org.zonan.Zonan.yml), [`packaging/linux/build-deb.sh`](../packaging/linux/build-deb.sh), [`packaging/macos/create-dmg.sh`](../packaging/macos/create-dmg.sh).
- Документация подписи и выпуска: [`docs/signing-and-release.md`](signing-and-release.md).

## Этап 5 — Дополнительные модули

- [`core-rs/crates/plugin-client/src/webdav.rs`](../core-rs/crates/plugin-client/src/webdav.rs) — WebDAV-клиент (`PROPFIND` XML-парсер, `PUT`/`GET` бэкапов истории в JSON, запрет редиректов и незащищённого удалённого HTTP).
- [`core-rs/crates/watch-party/`](../core-rs/crates/watch-party/) — опциональный WebSocket-сервер (RFC 6455, SHA-1/Base64 без сторонних крипто-крейтов, `#![forbid(unsafe_code)]`, вход по PIN, рассылка `play`/`pause`/`seek`/`rate`/`chat`). Включается флагом `core-api/watch-party`, по умолчанию выключен.
- [`core-rs/crates/core-api/src/remote.rs`](../core-rs/crates/core-api/src/remote.rs) — отдельный от Range-прокси LAN-пульт / Companion API с проверкой 6-значного PIN в постоянном времени (`X-Zonan-Pin`).
- [`app/lib/player/chapter_utils.dart`](../app/lib/player/chapter_utils.dart) — определение и пропуск глав `intro`/`opening`/`credits`/`титры`.
- [`app/lib/integrations/scrobbler.dart`](../app/lib/integrations/scrobbler.dart) — интерфейс Trakt/Simkl (отключён по умолчанию, 0 сетевых запросов).
- [`app/lib/integrations/companion_client.dart`](../app/lib/integrations/companion_client.dart) — тонкий companion-клиент для управления хостом по PIN.
- Нормализация громкости (`dynaudnorm`) — автоматически недоступна при активном «Режиме тапка».

## Результаты финальных проверок (этапы 0–5)

- **Rust workspace**: `cargo fmt --all --check`, `cargo clippy --offline --workspace --all-features --all-targets -- -D warnings`, **33 из 33 тестов** прошли (`catalog-db`: 7, `core-api`: 6, `media-cli`: 2, `p2p-proxy`: 11, `plugin-client`: 5, `watch-party`: 2).
- **Flutter**: `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub` (0 проблем), **13 из 13 тестов** прошли (`chapter_utils_test`, `playback_profile_test`, `track_selector_test`, `theme_and_cache_test`, `shell_test`).
- **Чистота релиза**: `python tools/check_release_hygiene.py` → `OK release hygiene checks passed`.
- **Windows x64 Release** (`zonan.exe` + `core_api.dll`):
  - `WindowHandleMs`: **164 мс**
  - `WorkingSetMiB`: **104,2 МиБ**
  - `PrivateMiB`: **170,8 МиБ**
  - `CpuPercent`: **0,052%**
  - `TcpSockets` / `UdpSockets`: **0 / 0**
  - `ExitCode`: **0**
- **Android ARMv7 / ARM64 Release APK** (с `libcore_api.so`, `zipalign -P 16`, проверкой манифеста и ELF 16 КиБ):
  - `app-armeabi-v7a-mobile-release.apk` — **33,6 MiB** (`OK`)
  - `app-arm64-v8a-mobile-release.apk` — **40,0 MiB** (`OK`)
  - `app-armeabi-v7a-tv-release.apk` — **33,6 MiB** (`OK`)
  - `app-arm64-v8a-tv-release.apk` — **40,0 MiB** (`OK`)

## Оставшиеся проверки на реальном железе

- Сборка и прогон macOS universal `.dmg`, iOS `.ipa` и Linux AppImage/Flatpak требуют соответствующих ОС/SDK (команды и CI-матрица готовы).
- Физические Android TV / смартфоны: проверка `hwdec=mediacodec`, `PlaybackService`, PiP, внешнего плеера и инициализации `rustls-platform-verifier-android`.
- Подпись релизных APK/AAB/EXE/DMG/IPA требует сертификатов и секретов владельца проекта.
