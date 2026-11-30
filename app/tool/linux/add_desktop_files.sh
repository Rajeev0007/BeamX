#!/usr/bin/env bash
# Adds the desktop entry, AppStream metadata and icon to the Linux release
# bundle (under share/), so the .tar.gz, .deb, AppImage and Flatpak all use
# the same files. Usage: add_desktop_files.sh <bundle dir>
set -euo pipefail
bundle="$1"
here="$(cd "$(dirname "$0")" && pwd)"
id=io.github.rajeev0007.BeamX
install -Dm644 "$here/$id.desktop" "$bundle/share/applications/$id.desktop"
install -Dm644 "$here/$id.metainfo.xml" "$bundle/share/metainfo/$id.metainfo.xml"
install -Dm644 "$here/$id.png" "$bundle/share/icons/hicolor/256x256/apps/$id.png"
