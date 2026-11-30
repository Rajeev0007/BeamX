#!/usr/bin/env bash
# Writes a Flathub manifest that installs the released Linux bundle.
# Usage: flatpak_manifest.sh <BeamX-linux-x64.tar.gz> <out.yml>
# The download URL points at the release for $GITHUB_REF_NAME (a tag).
set -euo pipefail
tarball="$1"
out="$2"
id=io.github.rajeev0007.BeamX
repo="${GITHUB_REPOSITORY:-Rajeev0007/BeamX}"
tag="${GITHUB_REF_NAME:-v0.0.0-dev}"
sha=$(sha256sum "$tarball" | cut -d' ' -f1)
cat > "$out" <<MANIFEST
app-id: $id
runtime: org.freedesktop.Platform
runtime-version: '24.08'
sdk: org.freedesktop.Sdk
command: beamx
finish-args:
  - --share=ipc
  - --share=network
  - --socket=x11
  - --socket=pulseaudio
  - --device=dri
  - --filesystem=xdg-download
modules:
  - name: beamx
    buildsystem: simple
    build-commands:
      - mkdir -p /app/beamx /app/bin
      - cp -r . /app/beamx/
      - ln -s /app/beamx/beamx /app/bin/beamx
      - install -Dm644 share/applications/$id.desktop /app/share/applications/$id.desktop
      - install -Dm644 share/metainfo/$id.metainfo.xml /app/share/metainfo/$id.metainfo.xml
      - install -Dm644 share/icons/hicolor/256x256/apps/$id.png /app/share/icons/hicolor/256x256/apps/$id.png
    sources:
      - type: archive
        url: https://github.com/$repo/releases/download/$tag/$(basename "$tarball")
        sha256: $sha
        strip-components: 0
MANIFEST
