#!/usr/bin/env bash
# Prints --build-name/--build-number flags for `flutter build`.
#
# On a tag like v0.2.0 or v0.2.0-preview the version becomes 0.2.0.
# The build number is the GitHub Actions run number, so every build is
# higher than the last one and Android accepts it as an update.
set -euo pipefail

args=()
if [[ "${GITHUB_REF_TYPE:-}" == "tag" ]]; then
  full="${GITHUB_REF_NAME#v}"
  name="${full%%-*}"
  if [[ "$name" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    args+=("--build-name=$name")
  fi
  # Shown in Settings → About.
  args+=("--dart-define=BEAMX_VERSION=$full")
fi
# Official builds: the BeamX server and relay (repository settings, see
# docs/SETUP.md "Before launch"). Left out when not set.
for name in BEAMX_SERVER BEAMX_TURN_URL BEAMX_TURN_USERNAME BEAMX_TURN_PASSWORD; do
  value="${!name:-}"
  if [[ -n "$value" ]]; then
    if [[ "$value" =~ [[:space:]] ]]; then
      echo "version_args.sh: $name must not contain spaces" >&2
      exit 1
    fi
    args+=("--dart-define=$name=$value")
  fi
done
if [[ -n "${BEAMX_SERVER:-}" && ! "$BEAMX_SERVER" =~ ^wss://[^/]+/ ]]; then
  echo "version_args.sh: BEAMX_SERVER must look like wss://host/beamx" >&2
  exit 1
fi
# Plus 10000: earlier releases also had per-phone-type APKs, whose Android
# version codes were 1000 or 2000 plus the run number. The single APK must
# stay above those, or phones refuse it as a downgrade.
if [[ -n "${GITHUB_RUN_NUMBER:-}" ]]; then
  args+=("--build-number=$((GITHUB_RUN_NUMBER + 10000))")
fi
echo "${args[@]:-}"
