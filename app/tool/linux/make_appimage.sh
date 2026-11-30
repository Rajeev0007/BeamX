#!/usr/bin/env bash
# Packages the Linux release bundle as an AppImage, which runs on most
# distributions without installing. Usage: make_appimage.sh <out.AppImage>
# Run add_desktop_files.sh on the bundle first.
set -euo pipefail
out="$(realpath -m "$1")"
bundle=build/linux/x64/release/bundle
id=io.github.rajeev0007.BeamX
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Pinned tools, checked against their published SHA-256.
tool_url=https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage
tool_sha=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
runtime_sha=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d
curl -fsSL -o "$work/appimagetool" "$tool_url"
curl -fsSL -o "$work/runtime" "$runtime_url"
echo "$tool_sha  $work/appimagetool" | sha256sum -c -
echo "$runtime_sha  $work/runtime" | sha256sum -c -
chmod +x "$work/appimagetool"

app="$work/BeamX.AppDir"
mkdir -p "$app/usr/bin"
cp -r "$bundle/." "$app/usr/bin/"
cp "$bundle/share/applications/$id.desktop" "$app/$id.desktop"
cp "$bundle/share/icons/hicolor/256x256/apps/$id.png" "$app/$id.png"
mkdir -p "$app/usr/share"
cp -r "$bundle/share/." "$app/usr/share/"
cat > "$app/AppRun" <<'RUN'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
exec "$here/usr/bin/beamx" "$@"
RUN
chmod +x "$app/AppRun"

ARCH=x86_64 "$work/appimagetool" --appimage-extract-and-run \
  --runtime-file "$work/runtime" "$app" "$out"
