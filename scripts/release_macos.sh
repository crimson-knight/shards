#!/usr/bin/env bash
# The signed compiler runs on a newer host. Only its verified object crosses
# into the final build on the supported macOS runner.
set -euo pipefail
refuse() { echo "$1" >&2; exit 1; }
minimum=$(cat scripts/macos_minimum)
[[ $(uname -m) == arm64 && $(sw_vers -productVersion) == "${minimum%%.*}."* ]] ||
  refuse 'expected the minimum macOS arm64 runner'
check() { python3 -B scripts/check_macos_minimum.py "$minimum" "$@"; }
verify() {
  local actual
  [[ -f $1 && ! -L $1 ]] || refuse "missing input $1"
  actual=$(shasum -a 256 < "$1")
  [[ ${actual%% *} == "$2" ]] || refuse "checksum mismatch $1"
}

verify bin/minecart.o "${OBJECT_SHA256:-}"
check object bin/minecart.o

# Homebrew bdw-gc 8.2.12, arm64 Sequoia. Verify the bottle and the exact
# member, and check every object before passing it to the linker.
digest=4946f5bffaceac9224502320f941350ab5301293e876d947d57926468b880941
curl -fsSL --retry 3 -H 'Authorization: Bearer QQ==' \
  "https://ghcr.io/v2/homebrew/core/bdw-gc/blobs/sha256:$digest" -o bin/collector.tar.gz
verify bin/collector.tar.gz "$digest"
tar -xOzf bin/collector.tar.gz bdw-gc/8.2.12/lib/libgc.a >bin/libgc.a
verify bin/libgc.a 0fec25d338466caa9c7c7de4cdc7475e40ae611f9ddcde9f4cf9d0ca8b7edeb8
check library bin/libgc.a
/usr/bin/time -l xcrun clang -arch arm64 -mmacosx-version-min="$minimum" -Wl,-fatal_warnings \
  -rdynamic -o bin/minecart bin/minecart.o bin/libgc.a
make bin/shards-alpha
