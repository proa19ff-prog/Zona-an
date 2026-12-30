# Этап 0. Протокол проверки

Рабочая станция — Windows 11 x64, Ryzen 5 5500, 16 ГБ RAM. На ней проверены Windows и кросс-компиляция Android. Linux и Apple входят в матрицу CI. Удалённый запуск workflow не выполнялся.

## Инструменты

| Компонент | Состояние |
| --- | --- |
| Rust | rustc и Cargo 1.99.1, MSVC x64. Установлены rustfmt и Clippy. |
| Flutter | Stable 3.47.8, Dart 3.13.7. `flutter doctor -v` распознал Android и Visual Studio. |
| Windows | Visual Studio Build Tools 2026 18.11.3, Windows SDK 10.0.26100.0 |
| Android | Microsoft OpenJDK 17.0.21, SDK Platform 36, Build Tools 36.0.0, NDK r28c, Gradle 9.3.1, AGP 9.1.0, cargo-ndk 4.1.2 |
| Apple | Кросс-сборка для iPhone и macOS требует macOS и Xcode. На текущем хосте они недоступны. |

Flutter обнаружил несколько копий adb. Проверка выполнялась с adb из Android SDK. Подключённых Android-устройств не было. Локально доступен образ эмулятора x86_64, который не заменяет проверку ARMv7 на ТВ-стике.

## Проверки и область действия

- `cargo fmt --all --check`, `cargo clippy --locked --workspace --all-targets --all-features -- -D warnings` и release-сборка ядра Windows прошли.
- `cargo test --release --locked --workspace --all-features` на Windows выполнил три теста. Проверены разбор синтетического magnet без трекеров, создание клиента rustls без отправки запроса и работа с 64-битным числом в SQLite в памяти. Сессия P2P не запускалась.
- `dart format`, `flutter analyze` и три widget-теста прошли. Проверялись стартовый экран, размер текста, отсутствие ошибок разметки и последующих запланированных кадров на трёх размерах экрана.
- `actionlint 1.7.12` проверил синтаксис GitHub Actions. Подпись и публикация в workflow отсутствуют.
- В дереве штатных зависимостей Rust для Windows x64 и двух ARM ABI есть reqwest 0.12.28, rustls 0.23.49 и WebPKI roots. Системные OpenSSL, native-tls и watch-party отсутствуют. Это проверка Rust-дерева зависимостей, не аудит всех сторонних медиакодеков.

### Решения по совместимости

- Версия [librqbit 8.1.1](https://docs.rs/crate/librqbit/8.1.1/features) закреплена с `default-features = false` и `rust-tls`. Она использует ту же ветку reqwest 0.12, что и клиент адаптеров. При переходе на 9.x с reqwest 0.13 следует повторно проверить выбор корневых сертификатов и [инициализацию системного верификатора Android через JVM](https://docs.rs/rustls-platform-verifier/latest/rustls_platform_verifier/android/index.html).
- Встроенная SQLite поставляется через rusqlite 0.44 с `bundled`. Такой выбор позволяет проверять один набор возможностей БД на всех целях.
- `media_kit 1.2.6`, `media_kit_video 2.0.1`, `media_kit_libs_video 1.0.7` и `media_kit_libs_android_video 1.3.8` зафиксированы в pubspec.lock. На Windows в Release есть libmpv-2.dll, на Android — libmpv.so и libmediakitandroidhelper.so.
- Плагин Windows выводил предупреждения CMake CMP0175 при распаковке зависимостей. Архивы удалось загрузить и проверить через `tools/windows-media.ps1`. Кэширование в каталоге сборки и локальная установка рядом с EXE не требуют прав на запись в Program Files.
- На этапе 0 `core-api` ещё не экспортирует функции. Размер пустой DLL или SO не отражает будущий размер ядра. Для проверки реальной линковки cargo-ndk отдельно собирает исполняемый тест `stack`. Соединение Flutter с Rust и одновременная работа с libmpv относятся к этапу 2.

### Windows

Воспроизводимая проверка после сборки — `./tools/windows-smoke.ps1` из корня проекта. Скрипт запускает скрытое окно, замеряет процесс и отправляет WM_CLOSE только этому экземпляру.

| Показатель | Два успешных запуска |
| --- | --- |
| Working set | 87,6–89,0 МиБ |
| Private bytes | 156,9–158,4 МиБ |
| CPU за 5 секунд, доля всех 12 логических процессоров | 0–0,026% |
| TCP / UDP в момент проверки | 0 / 0 |
| Код выхода после WM_CLOSE | 0 |

Working set обозначает резидентные страницы. Private bytes отражают частную выделенную память процесса. Эти показатели нельзя складывать. Замеры получены для скрытой статической оболочки. Загрузка медиатеки, первый видимый кадр, декодирование и целевой старый ПК не измерялись.

### Android

Для `armv7-linux-androideabi` и `aarch64-linux-android` успешно скомпилированы и слинкованы `libcore_api.so` и тест `stack`. Оба тестовых ELF зависят динамически только от `libdl.so`, `libm.so` и `libc.so`. На Android тестовые файлы не выполнялись. Оба прогона `check_android.py` прошли, включая проверку выравнивания ARM64 и структуры AAB.

| Вариант | armeabi-v7a APK | arm64-v8a APK | AAB |
| --- | ---: | ---: | ---: |
| mobile | 23,3 МиБ | 26,7 МиБ | 38,2 МиБ |
| tv | 23,3 МиБ | 26,7 МиБ | 38,2 МиБ |

Все шесть пакетов — unsigned release. Для установки APK потребуется подпись. В release-манифестах пока отсутствует разрешение INTERNET. В обоих TV APK проверены Leanback, баннер PNG 320×180 и `android.hardware.touchscreen required="false"`.

Проверка `tools/check_android.py` использует aapt2, zipalign и читает заголовки ELF. Она сверяет архитектуру и полноту пакетов, а также [выравнивание сегментов ARM64 для 16 КиБ](https://developer.android.com/guide/practices/page-sizes). В первом AAB были две библиотеки x86_64 от media_kit без ядра Flutter для x86_64. Фильтр Gradle исправлен, обе финальные сборки AAB содержат только запрошенные ARM ABI.

В следующих проверках нужны реальные Android и Android TV, MediaCodec, перемотка, память под нагрузкой, остановка сервиса и работа с пультом. В поставке media_kit есть статический веб-ресурс HLS около 366 КиБ. Оболочка не использует WebView и не исполняет этот файл. При оптимизации релизов стоит проверить возможность исключить его на нативных платформах.
