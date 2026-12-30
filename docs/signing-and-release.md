# Подпись релизов и проверка чистоты сборок (Этап 4)

## 1. Контроль перед публикацией
Запускайте автоматическую проверку из корня репозитория:

```sh
python tools/check_release_hygiene.py
```

Скрипт проверяет:
- отсутствие зашитых ключей/токенов (`sk-`, `ghp_`, `AKIA`, `PRIVATE KEY`) и файлов `.env`, `*.p12`, `*.jks`, `*.mobileprovision` в отслеживаемых исходниках;
- отсутствие `unwrap()` / `expect()` в рабочем коде `core-rs/crates/*/src/`;
- отсутствие отладочных фикстур, телеметрии и рекламных SDK (`firebase`, `analytics`, `sentry`, `crashlytics`, `admob`);
- наличие чистых C-FFI экспортов и заголовка `core-rs/include/zonan_core.h`.

## 2. Android / Android TV (APK + AAB)
1. Создайте release keystore вне репозитория:
   ```sh
   keytool -genkey -v -keystore ~/zonan-release.jks -keyalg RSA -keysize 4096 -validity 10000 -alias zonan
   ```
2. Задайте переменные окружения в CI (GitHub Secrets) — никогда не коммитьте ключи:
   - `ANDROID_KEYSTORE_BASE64`
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS`
   - `ANDROID_KEY_PASSWORD`
3. Перед сборкой упакуйте `libcore_api.so` через `tools/android-core.ps1` (Windows) или `cargo ndk -P 24 -t armeabi-v7a -t arm64-v8a build --locked --release -p core-api --lib` (Linux).
4. Проверьте готовые APK/AAB:
   ```sh
   python tools/check_android.py mobile
   python tools/check_android.py tv
   ```

## 3. Windows x64
- Каталог `app/build/windows/x64/runner/Release/` должен содержать `zonan.exe`, `core_api.dll`, `libmpv-2.dll`, `flutter_windows.dll`, `data/` и ANGLE DLL.
- Подпись Authenticode выполняется через `signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 zonan.exe core_api.dll`.

## 4. Linux x64 / arm64
- `.deb`: `packaging/linux/build-deb.sh <version> <amd64|arm64>`
- Flatpak: `flatpak-builder --force-clean build-dir packaging/flatpak/org.zonan.Zonan.yml`
- AppImage: упакуйте `bundle/` с `lib/libcore_api.so` и системной зависимостью `libmpv`.

## 5. macOS Universal (.dmg) и iOS (.ipa)
- macOS: `codesign --deep --force --options runtime --sign "$MACOS_IDENTITY" zonan.app`, затем `packaging/macos/create-dmg.sh <version>` и `xcrun notarytool submit`.
- iOS/iPadOS: статическая линковка `libcore_api.a` (с `--target aarch64-apple-ios`), подпись профилем App Store / Ad-Hoc (`APPLE_TEAM_ID`), foreground-only P2P без динамической загрузки кода.
- tvOS: использует заголовок `core-rs/include/zonan_core.h` через ту же C-FFI границу.
