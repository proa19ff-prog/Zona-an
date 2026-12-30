# Build and stage Rust core-api shared libraries for Android split-per-ABI builds.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$cargoTools = Join-Path $root 'artifacts/cargo-tools/bin'
if (Test-Path -LiteralPath $cargoTools) {
    $env:PATH = "$cargoTools;$env:PATH"
}
if (-not $env:ANDROID_NDK_HOME -and $env:ANDROID_HOME) {
    $env:ANDROID_NDK_HOME = Join-Path $env:ANDROID_HOME 'ndk/28.2.13676358'
}

Push-Location (Join-Path $root 'core-rs')
try {
    cargo ndk -P 24 -t armeabi-v7a -t arm64-v8a build --locked --release -p core-api --lib
} finally {
    Pop-Location
}

$map = @{
    'armeabi-v7a' = 'armv7-linux-androideabi'
    'arm64-v8a' = 'aarch64-linux-android'
}
foreach ($abi in $map.Keys) {
    $src = Join-Path $root "core-rs/target/$($map[$abi])/release/libcore_api.so"
    $dstDir = Join-Path $root "app/android/app/src/main/jniLibs/$abi"
    New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
    Copy-Item -LiteralPath $src -Destination (Join-Path $dstDir 'libcore_api.so') -Force
    Write-Output "Staged $abi/libcore_api.so"
}
