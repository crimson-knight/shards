#!/usr/bin/env bash
# Run the workflow's shell bodies on fixtures, including its actual tar commands.
set -euo pipefail
scripts=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/test/release_helpers.sh
source "$scripts/test/release_helpers.sh"
root=$(cd "$scripts/.." && pwd)
cd "$RELEASE_TMP"
step() {
  ruby -ryaml -e '
    jobs = YAML.load_file(ARGV.first).fetch("jobs")
    puts jobs.fetch(ARGV[1]).fetch("steps").find { |s| s["name"] == ARGV[2] }.fetch("run")
  ' "$root/.github/workflows/release.yml" "$1" "$2"
}
step build 'Package binary' > package
step release 'Pin release assets and source commit' > pin
step build 'Verify dependencies and build for the baseline CPU' | sed 's|/usr/bin/time|dry-run|g' > build
step macos-object 'Compile the Mac object' | sed 's|/usr/bin/time|dry-run|g' > compile
mkdir bin tools man scripts
cp "$root"/{LICENSE,VERSION,Makefile,docs.mk} .
cp "$root"/man/{shards.1,shard.yml.5} man/
cp "$scripts/shards-alpha" scripts/; cp scripts/shards-alpha bin/
cp "$scripts"/{macos_minimum,check_macos_minimum.py,release_macos.sh} scripts/
minimum=$(cat scripts/macos_minimum)
export GIT_DIR="$root/.git" GIT_WORK_TREE="$RELEASE_TMP" PATH="$RELEASE_TMP/tools:$PATH"
export ARCHIVE=minecart-darwin-arm64.tar.gz MINECART_NO_DEPRECATION=1
cat > tools/dry-run <<'EOF'
#!/bin/bash
set -eu
[[ $1 == "$TIME_FLAG" && $2 == make ]] || { echo "wrong build environment or measurement command"; exit 1; }
shift 2
make -n "$@" > command
grep -F "crystal-alpha build --mcpu $CPU --release-units 8 ${CROSS:-}--release " command >/dev/null ||
  { echo 'published build requires fixed CPU, eight partitions and release mode'; cat command; exit 1; }
EOF
printf '#!/bin/sh\necho "$ARCH"\n' > tools/uname
printf '#!/bin/sh\ntest "$*" = "run scripts/verify_vendored_dependencies.cr"\n' > tools/crystal-alpha
chmod +x tools/*
mkdir -p src/templates
touch src/templates/item.ecr
export CPU TIME_FLAG RUNNER_OS ARCH
RUNNER_OS='' ARCH=arm64 expect 1 'unsupported runner -arm64' bash build
RUNNER_OS=Linux ARCH=arm64 expect 1 'unsupported runner Linux-arm64' bash build
RUNNER_OS=Linux ARCH=x86_64 CPU=x86-64 TIME_FLAG=-v expect 0 '' bash build
RUNNER_OS=Linux ARCH=aarch64 CPU=generic TIME_FLAG=-v expect 0 '' bash build
RUNNER_OS=macOS ARCH=arm64 expect 1 'unsupported runner macOS-arm64' bash build
export GITHUB_OUTPUT="$PWD/receipt"
python3 -B "$scripts/test/test_macos_minimum.py" object
CPU=apple-m1 TIME_FLAG=-l CROSS="--cross-compile --target=aarch64-apple-macosx$minimum " \
  expect 0 "minecart.o: macOS $minimum" bash compile
expect 0 "digest=$(shasum -a 256 bin/minecart.o | cut -c1-64)" cat receipt
printf '#!/bin/sh\necho "$SYSTEM_VERSION"\n' > tools/sw_vers
chmod +x tools/sw_vers
export ARCH=arm64 SYSTEM_VERSION=$minimum
SYSTEM_VERSION=26.7 expect 1 'expected the minimum macOS arm64 runner' bash scripts/release_macos.sh
ARCH=x86_64 expect 1 'expected the minimum macOS arm64 runner' bash scripts/release_macos.sh
OBJECT_SHA256='' expect 1 'checksum mismatch bin/minecart.o' bash scripts/release_macos.sh
OBJECT_SHA256=wrong expect 1 'checksum mismatch bin/minecart.o' bash scripts/release_macos.sh
printf '#!/bin/sh\nprintf changed > bin/collector.tar.gz\n' > tools/curl
chmod +x tools/curl
OBJECT_SHA256=$(cut -d= -f2 receipt) expect 1 "minecart.o: macOS $minimum
checksum mismatch bin/collector.tar.gz" bash scripts/release_macos.sh
rm bin/minecart.o
expect 1 'missing input bin/minecart.o' bash scripts/release_macos.sh
export RUNNER_OS=Linux

cat > bin/minecart <<'EOF'
#!/bin/sh
echo "Minecart ${VERSION_TEXT-$(cat VERSION)} [abc]"
exit "${STATUS:-0}"
EOF
chmod +x bin/minecart
pack() {
  rm -rf dist unpacked
  expect "$1" "$2" bash package
}
pack 0 ''
expect 0 $'minecart\nshards-alpha\nLICENSE\nshards.1\nshard.yml.5' tar tzf "$ARCHIVE"
tar xzf "$ARCHIVE" minecart shards.1 shard.yml.5
version=$(cat VERSION)
for page in shards.1 shard.yml.5; do
  expect 0 '1' grep -Fxc '.\"    Source: shards '"$version" "$page"
  expect 0 '1' grep -Fc "\"shards $version\" " "$page"
done
VERSION_TEXT='' pack 1 'startup failed minecart'
VERSION_TEXT=${version%?} pack 1 'startup failed minecart'
VERSION_TEXT=${version}0 pack 1 'startup failed minecart'
STATUS=1 pack 1 'startup failed minecart'
printf '#!/bin/sh\nexit 1\n' > bin/shards-alpha
pack 1 'startup failed shards-alpha'

mkdir -p artifacts/native
for target in darwin-arm64 linux-arm64 linux-x86_64; do
  printf x > "artifacts/native/minecart-$target.tar.gz"
done
python3 -B "$scripts/test/test_macos_minimum.py" fixture artifacts/native/minecart-darwin-arm64.tar.gz "$minimum"
export GITHUB_SHA GITHUB_REF
GITHUB_REF=refs/tags/v$version
commit=$(git rev-parse HEAD)
for GITHUB_SHA in '' "${commit%?}" "${commit}0" "x${commit#?}"; do
  expect 1 'checkout does not match GITHUB_SHA' bash pin
done
GITHUB_SHA=$commit
GITHUB_REF='' expect 1 'missing GITHUB_REF' bash pin
for GITHUB_REF in refs/tags/ "refs/tags/v${version%?}" "refs/tags/v${version}0" "refs/tags/x$version"; do
  expect 1 "expected tag v$version" bash pin
done
for GITHUB_REF in refs/heads/release/test "refs/tags/v$version"; do
  expect 0 '' bash pin
  expect 0 "minecart: macOS $minimum" "$scripts/check_release_archives.sh" release_assets
  rm -rf release_assets
done
report "Release workflow"
