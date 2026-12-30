# Windows fallback after pub get resolved packages but could not create symlinks.
$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot '../app'
$plugins = (Get-Content -Raw -LiteralPath (Join-Path $app '.flutter-plugins-dependencies') | ConvertFrom-Json).plugins
foreach ($platform in 'windows', 'linux') {
    $directory = Join-Path $app "$platform/flutter/ephemeral/.plugin_symlinks"
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    foreach ($plugin in $plugins.$platform) {
        if ($plugin.name -notmatch '^[a-zA-Z0-9_]+$') { throw 'Unexpected plugin name' }
        $target = (Get-Item -LiteralPath $plugin.path).FullName.TrimEnd('\')
        $link = Join-Path $directory $plugin.name
        if (!(Test-Path -LiteralPath $link)) {
            New-Item -ItemType Junction -Path $link -Target $target | Out-Null
        } elseif ((Get-Item -LiteralPath $link).Target.TrimEnd('\') -ne $target) {
            throw "Stale plugin link at $link. Run flutter clean before retrying."
        }
    }
}
