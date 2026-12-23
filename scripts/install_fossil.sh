#!/usr/bin/env bash
# Installs Fossil 2.28 for the resolver specs on a macOS or Windows runner.
# fossil-scm.org answers downloads by programs with a robot-check page, so the
# packages come from conda-forge: .github/fossil/<platform>.lock names each one
# by exact build and sha256, and micromamba refuses a package that differs.
# Usage: install_fossil.sh FOLDER (created by this script)
set -euo pipefail

folder=${1:?usage: install_fossil.sh FOLDER}
release=https://github.com/mamba-org/micromamba-releases/releases/download/2.10.0-1

case "${RUNNER_OS:-}-${RUNNER_ARCH:-}" in
  macOS-ARM64)
    platform=osx-arm64 fossil=bin/fossil
    digest=488515013ecdeb3756bb81439a58d612866abecd0b3f3bbbc69de5e31a04efff ;;
  macOS-X64)
    platform=osx-64 fossil=bin/fossil
    digest=0d6a447ffb45a422089b10da0ee284a975e3c511e8445d561ce527626c542324 ;;
  Windows-X64)
    platform=win-64 fossil=Scripts/fossil.exe
    digest=6435d25936a58e4c23c83429f5e9d925405929725a10107aa2c6b38527eadb79 ;;
  *)
    echo "No pinned Fossil for this runner: ${RUNNER_OS:-?} ${RUNNER_ARCH:-?}" >&2
    exit 1 ;;
esac

lock=$(cd "$(dirname "$0")/../.github/fossil" && pwd)/$platform.lock
[ -f "$lock" ] || { echo "Missing $lock" >&2; exit 1; }
mkdir "$folder"
cd "$folder"
curl -fsSL --retry 3 -o micromamba.exe "$release/micromamba-$platform"
if command -v sha256sum > /dev/null; then
  echo "$digest  micromamba.exe" | sha256sum -c -
else
  echo "$digest  micromamba.exe" | shasum -a 256 -c -
fi
chmod +x micromamba.exe
MAMBA_ROOT_PREFIX="$PWD/packages" ./micromamba.exe create --yes --quiet --prefix "$PWD/env" --file "$lock"
if [ "$platform" = win-64 ]; then
  # Windows looks for a program's libraries in its own folder first.
  cp env/*.dll env/Library/bin/*.dll env/Scripts/
fi
"env/$fossil" version
