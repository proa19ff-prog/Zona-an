# Optional cache priming for CMake on Windows. Matches media_kit_libs_windows_video 1.0.11.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$cache = Join-Path $PSScriptRoot '../app/build/windows/x64'
New-Item -ItemType Directory -Force -Path $cache | Out-Null
$archives = @{
    'https://github.com/media-kit/libmpv-win32-video-build/releases/download/2023-09-24/mpv-dev-x86_64-20230924-git-652a1dd.7z' = 'DCE982222D7A23E4A1C6F0FB6CC39F6E899A6714624B95EA49CFF6558EE97572'
    'https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z' = 'CC5911BB15D596FD5A2B362613AD35B7093B427117269A7359054A65746A5F9A'
}
foreach ($url in $archives.Keys) {
    $file = Join-Path $cache ([IO.Path]::GetFileName($url))
    if ((Test-Path -LiteralPath $file) -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $archives[$url]) {
        continue
    }
    $part = "$file.download"
    Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $part -TimeoutSec 180
    if ((Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash -ne $archives[$url]) {
        throw "Unexpected SHA256 for $url"
    }
    Move-Item -LiteralPath $part -Destination $file -Force
}
