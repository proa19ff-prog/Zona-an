#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
ARCH="${2:-amd64}"
BUNDLE_DIR="${3:-app/build/linux/x64/release/bundle}"
CORE_SO="${4:-core-rs/target/release/libcore_api.so}"
OUT_DIR="artifacts"
PKG_ROOT="$(mktemp -d)"

trap 'rm -rf "$PKG_ROOT"' EXIT

install -d "$PKG_ROOT/DEBIAN"
install -d "$PKG_ROOT/opt/zonan/lib"
install -d "$PKG_ROOT/usr/bin"
install -d "$PKG_ROOT/usr/share/applications"

cp -r "$BUNDLE_DIR"/* "$PKG_ROOT/opt/zonan/"
install -Dm755 "$CORE_SO" "$PKG_ROOT/opt/zonan/lib/libcore_api.so"
ln -s /opt/zonan/zonan "$PKG_ROOT/usr/bin/zonan"

cat > "$PKG_ROOT/DEBIAN/control" <<EOF
Package: zonan
Version: ${VERSION}
Section: video
Priority: optional
Architecture: ${ARCH}
Depends: libgtk-3-0, libmpv2 | libmpv1, liblzma5
Maintainer: Zonan Contributors
Description: Lightweight cross-platform media center and torrent player
 Zero ads, zero telemetry, Rust core + Flutter UI.
EOF

cat > "$PKG_ROOT/usr/share/applications/org.zonan.Zonan.desktop" <<EOF
[Desktop Entry]
Name=Zonan
Exec=/opt/zonan/zonan
Type=Application
Categories=AudioVideo;Video;Player;
Terminal=false
EOF

mkdir -p "$OUT_DIR"
dpkg-deb --build "$PKG_ROOT" "${OUT_DIR}/zonan_${VERSION}_${ARCH}.deb"
echo "Built ${OUT_DIR}/zonan_${VERSION}_${ARCH}.deb"
