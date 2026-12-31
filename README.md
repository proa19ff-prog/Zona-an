# Лёгкий медиацентр на Rust и Flutter

`Zon-an` — сокращение от «аналог Zona». `zonan` и `org.zonan.zonan` остаются временными идентификаторами сборки до выбора имени. Проект не содержит рекламы, SDK аналитики или фонового сбора данных.

**Все этапы 0–5 реализованы.** В Rust работают локальная библиотека, демо-каталог Blender, SQLite (миграции v1–v3, история, закладки, дорожки, настройки, кэш TMDB), HTTP Range-прокси, P2P-стриминг через librqbit, версионированный C ABI, WebDAV-клиент/бэкап, LAN-пульт с PIN и опциональный WebSocket Watch Party. В Flutter реализованы адаптивные оболочки Desktop / Mobile / 10-foot TV, плеер на `media_kit` / `libmpv`, «Режим тапка», темы (`Тёмная` / `OLED` / `Светлая`), карточка тайтла, настройки и Android `PlaybackService`.

[Этап 1](docs/stage-1.md) · [Этап 2](docs/stage-2.md) · [Этапы 3–5](docs/stage-3-5.md) · [Подпись и релиз](docs/signing-and-release.md) · [Архитектура](docs/architecture.md) · [GitHub Actions](.github/workflows/ci.yml)

[Редизайн, результаты проверки и ограничения](docs/ui-review.md)

## Быстрый запуск

Из корня проекта выполните команды ниже. `demo` работает локально. `verify-demo` обращается к официальным архивам Blender и проверяет заголовки контейнеров через два локальных пира.

```sh
cd core-rs
cargo build --locked --release -p media-cli
cargo run --locked --release -p media-cli -- demo
cargo run --locked --release -p media-cli -- verify-demo
```

Для повторных запусков используйте готовый `core-rs/target/release/media-cli` (в Windows с расширением `.exe`). Список команд доступен через `--help`. Для проверки собственного видео выполните `media-cli verify-file "путь/к/фильму.mkv"`.

## Что где находится

- `core-rs/crates/` — `core-api`, `p2p-proxy`, `catalog-db`, `plugin-client`, отдельный `media-cli` и опциональный `watch-party`.
- `app/lib/` — точка входа и границы `desktop/`, `mobile/`, `tv/`, `player/`. Пять нативных runner-проектов находятся в `app/`.
- `tools/` — проверка Android-пакетов и локальные помощники для Windows.

## Базовая проверка

Использованные версии — Rust 1.99.1, Flutter 3.47.8 stable с Dart 3.13.7, JDK 17, Android SDK 36, Build Tools 36.0.0, NDK r28c (28.2.13676358) и cargo-ndk 4.1.2. Зафиксированы `Cargo.lock` и `pubspec.lock`. Начинайте каждый блок из корня репозитория.

```sh
rustc -Vv
rustup show
flutter doctor -v
rustup component add clippy rustfmt
cd core-rs
cargo fmt --all --check
cargo clippy --locked --workspace --all-features --all-targets -- -D warnings
cargo test --locked --workspace --all-features
cargo build --release --locked -p core-api -p media-cli
```

Запускайте Cargo именно в `core-rs/`, чтобы он прочитал `.cargo/config.toml`. На Windows x64 при отсутствии NASM библиотека aws-lc-sys использует комплектные объектные файлы. PowerShell и bash понимают приведённые ниже команды Flutter.

```sh
cd app
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
```

### Windows 10/11 x64

Нужны Visual Studio Build Tools с Desktop development with C++, CMake и Windows SDK. Если Flutter после разрешения пакетов сообщил `Building with plugins requires symlink support`, можно выполнить из `app/` команды `../tools/flutter-links.ps1` и `flutter pub get --offline`. Скрипт создаёт junction только в генерируемых `ephemeral/.plugin_symlinks` без изменения системного режима разработчика.

```powershell
./tools/windows-media.ps1
cd app
flutter build windows --release --tree-shake-icons --no-pub
./build/windows/x64/runner/Release/zonan.exe
```

Скрипт загружает в кэш сборки архивы libmpv и ANGLE для версии плагина из lock-файла и сверяет SHA-256. Переносите каталог `Release` целиком. Для автоматической проверки старта, простоя и закрытия выполните из корня `./tools/windows-smoke.ps1`. Для Windows ARM64 потребуется отдельный набор нативных библиотек. Текущий пакет media_kit для Windows скачивает x86_64.

### Android и Android TV

Минимальная версия — API 24. Значения `compileSdk` и `targetSdk` задаёт закреплённая в CI версия Flutter. Нужны принятые лицензии SDK, `ANDROID_HOME`, JDK 17 и Python 3 для проверки артефактов. При нескольких установках проверьте `app/android/local.properties`, `flutter doctor -v` и путь к adb. Версия NDK для Cargo и Gradle должна совпадать.

Установите инструменты один раз, если их ещё нет. Команда `sdkmanager` находится в `<Android SDK>/cmdline-tools/latest/bin/`, в Windows это `sdkmanager.bat`.

```sh
sdkmanager "platforms;android-36" "build-tools;36.0.0" "ndk;28.2.13676358"
rustup target add armv7-linux-androideabi aarch64-linux-android
cargo install cargo-ndk --version 4.1.2 --locked
```

На этой машине cargo-ndk уже установлен локально в игнорируемом Git каталоге `artifacts/cargo-tools`. Для новой сессии PowerShell в корне проекта выполните следующее.

```powershell
$env:PATH = "$PWD/artifacts/cargo-tools/bin;$env:PATH"
$env:ANDROID_NDK_HOME = "$env:ANDROID_HOME/ndk/28.2.13676358"
```

В bash задайте `export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"`. Сборка тестового исполняемого файла проверяет линковку зависимостей даже при пустом публичном API.

```sh
cd core-rs
cargo ndk -P 24 -t armeabi-v7a -t arm64-v8a build --release --locked -p core-api --test stack
cargo ndk -P 24 -t armeabi-v7a -t arm64-v8a build --release --locked -p core-api --lib
cd ../app
flutter build apk --flavor mobile --release --split-per-abi --target-platform android-arm,android-arm64 --tree-shake-icons --no-pub
flutter build appbundle --flavor mobile --release --target-platform android-arm,android-arm64 --tree-shake-icons --no-pub
flutter build apk --flavor tv --release --split-per-abi --target-platform android-arm,android-arm64 --tree-shake-icons --no-pub
flutter build appbundle --flavor tv --release --target-platform android-arm,android-arm64 --tree-shake-icons --no-pub
python ../tools/check_android.py mobile
python ../tools/check_android.py tv
```

На Linux используйте `python3`, если команда `python` отсутствует. Проверка ожидает обычный `core-rs/target` и оба формата Android. Для проверки только APK добавьте `--apk-only`.

| Flutter | ABI | Rust target |
| --- | --- | --- |
| android-arm | armeabi-v7a | armv7-linux-androideabi |
| android-arm64 | arm64-v8a | aarch64-linux-android |

- APK — `app/build/app/outputs/flutter-apk/`. AAB — `app/build/app/outputs/bundle/{mobile,tv}Release/`.
- **Release APK и AAB не подписаны.** Для установки на подключённое устройство в режиме разработки используйте из `app/` команду `flutter run --flavor tv` или `flutter run --flavor mobile`.
- TV использует суффикс `.tv`, категории LAUNCHER и LEANBACK_LAUNCHER, баннер 320×180 и необязательный touchscreen. Совместимость с конкретными Fire TV определяется версией ОС, системными возможностями и проверкой на устройстве.
- Kotlin incremental отключён, чтобы сборка с кэшем Pub и исходниками на разных дисках Windows работала воспроизводимо. На слабо оснащённой машине ограничьте число задач сборки Rust флагом `-j 2`.

### Linux x86_64 и arm64

Собирайте на хосте соответствующей архитектуры. Используется системная libmpv. Пример для Ubuntu 24.04 после базовой проверки.

```sh
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev
cd app
flutter build linux --release --tree-shake-icons --no-pub
```

Рабочий каталог сборки — `app/build/linux/{x64,arm64}/release/bundle/`. Для AppImage и Flatpak потребуется отдельно учесть все динамические зависимости.

### macOS universal и iOS/iPadOS

На macOS нужны Xcode с платформенными SDK, инструменты командной строки и CocoaPods для плагинов без Swift Package Manager. В проектах установлены минимальные версии macOS 12 и iOS 15. Для universal нужны обе архитектуры у каждого фреймворка. Пример для bash или zsh.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios
cd core-rs
cargo build --locked --release -p core-api --target aarch64-apple-darwin --target x86_64-apple-darwin
lipo -create target/{aarch64,x86_64}-apple-darwin/release/libcore_api.dylib -output target/libcore_api.dylib
lipo -verify_arch x86_64 arm64 target/libcore_api.dylib
cargo build --locked --release -p core-api --target aarch64-apple-ios
cd ../app
flutter build macos --release --tree-shake-icons --no-pub
lipo -verify_arch x86_64 arm64 build/macos/Build/Products/Release/zonan.app/Contents/MacOS/zonan
flutter build ios --release --no-codesign --tree-shake-icons --no-pub
```

Сборка iOS без подписи проверяет компиляцию. Для IPA нужны Apple Team, подходящий Bundle ID и профиль подписи. На этапе 2 iOS будет статически линковать ядро и останавливать P2P при уходе из foreground. tvOS резервирует C ABI. Для Tizen, webOS и браузера запланирован отдельный тонкий клиент.

## CI и выпуск

Push в `main` и pull request запускают анализ и тесты. Ручной `workflow_dispatch` дополнительно запускает сборки без публикации. Подробные команды находятся в [ci.yml](.github/workflows/ci.yml).

| Цель | Runner | Текущая проверка | Целевой формат этапа 4 |
| --- | --- | --- | --- |
| Windows x64 | windows-2025 | Rust и Flutter Release | Каталог приложения |
| Linux x64 / arm64 | ubuntu-24.04 / ubuntu-24.04-arm | Две нативные сборки | AppImage, deb, манифест Flatpak |
| macOS | macos-26 | Две архитектуры Rust и проверка lipo | Universal DMG |
| Android mobile / TV | ubuntu-24.04 | Обе ARM ABI, APK, AAB, проверка манифеста и ELF | Подписанные APK и AAB |
| iOS/iPadOS | macos-26 | Rust arm64 и Flutter без подписи | IPA |

[Поддержка платформ Flutter](https://docs.flutter.dev/reference/supported-platforms) · [Сборка Android](https://docs.flutter.dev/deployment/android) · [Требования Android TV](https://developer.android.com/training/tv/get-started/create) · [Сборка iOS](https://docs.flutter.dev/deployment/ios) · [cargo-ndk](https://github.com/bbqsrc/cargo-ndk) · [media_kit](https://pub.dev/packages/media_kit)
