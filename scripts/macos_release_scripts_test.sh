#!/usr/bin/env bash
# Tests scripts/check_macos_binary_links.sh and scripts/stage_static_openssl.sh
# at their edges. An `otool` stand-in prints each case's file, so the test runs
# on Linux too. The version-references job runs it on every pull request.
#
#   scripts/macos_release_scripts_test.sh
set -euo pipefail

scripts="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
passed=0 failed=0
cd "$scratch"

mkdir tools
printf '#!/bin/sh\nshift\n[ -f "$1" ] || { echo "no file $1" >&2; exit 1; }\ncat "$1"\n' > tools/otool
chmod +x tools/otool

# expect NAME STATUS EXPECTED_OUTPUT COMMAND...: compares the command's exit
# status and its whole output (stdout and stderr).
expect() {
  local name="$1" wanted_status="$2" wanted_output="$3" status=0 output
  shift 3
  output="$(PATH="$scratch/tools:$PATH" "$@" 2>&1)" || status=$?
  if [ "$status" = "$wanted_status" ] && [ "$output" = "$wanted_output" ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'macos_release_scripts_test failed: %s: exit %s, wanted %s\n--- output\n%s\n--- wanted\n%s\n' \
      "$name" "$status" "$wanted_status" "$output" "$wanted_output" >&2
  fi
}

# links FILE LIBRARY...: writes what `otool -L` prints for a binary.
links() {
  local file="$1"
  shift
  echo "$file:" > "$file"
  [ $# -eq 0 ] || printf '\t%s (compatibility version 1.0.0, current version 1.0.0)\n' "$@" >> "$file"
}

check="$scripts/check_macos_binary_links.sh"
links system /usr/lib/libSystem.B.dylib /System/Library/Frameworks/Security.framework/Security
links homebrew /usr/lib/libSystem.B.dylib /opt/homebrew/opt/openssl@1.1/lib/libssl.1.1.dylib
links lookalike /usr/lib/libSystem.B.dylib /usr/library/libssl.dylib
links relative /usr/lib/libSystem.B.dylib @rpath/libssl.dylib
links nothing
echo "script: is not an object file" > script
: > empty

expect "system libraries only" 0 "" "$check" system
expect "a Homebrew library" 1 $'homebrew links libraries macOS does not ship:\n/opt/homebrew/opt/openssl@1.1/lib/libssl.1.1.dylib' "$check" homebrew
expect "a folder whose name starts like /usr/lib" 1 $'lookalike links libraries macOS does not ship:\n/usr/library/libssl.dylib' "$check" lookalike
expect "a library found at run time" 1 $'relative links libraries macOS does not ship:\n@rpath/libssl.dylib' "$check" relative
expect "a binary without links" 1 "nothing is not a macOS binary" "$check" nothing
expect "a shell script" 1 "script is not a macOS binary" "$check" script
expect "an empty file" 1 "empty is not a macOS binary" "$check" empty
expect "a missing file" 1 $'no file missing\nmissing is not a macOS binary' "$check" missing
expect "a bad file before a good one" 1 "script is not a macOS binary" "$check" script system
expect "no argument" 64 "usage: $check BINARY..." "$check"

stage="$scripts/stage_static_openssl.sh"
mkdir -p openssl/lib/pkgconfig
echo "license" > openssl/LICENSE.txt
for library in libssl libcrypto; do
  echo "$library archive" > "openssl/lib/$library.a"
  echo "$library dynamic" > "openssl/lib/$library.dylib"
  printf 'prefix=/x\nlibdir=${prefix}/lib\nVersion: 3.5.10\nLibs: -L${libdir}\n' > "openssl/lib/pkgconfig/$library.pc"
done

for folder in staged 'a&b|c\d'; do
  target="$scratch/$folder"
  expect "staging into '$folder'" 0 $'Staged OpenSSL 3.5.10\nPKG_CONFIG_PATH='"$target/lib/pkgconfig" "$stage" openssl "$target"
  expect "the libdir in '$folder'" 0 "libdir=$target/lib" grep '^libdir=' "$target/lib/pkgconfig/libcrypto.pc"
  expect "archives only in '$folder'" 0 $'libcrypto.a\nlibssl.a\npkgconfig' env LC_ALL=C ls "$target/lib"
  expect "the license in '$folder'" 0 "license" cat "$target/LICENSE.txt"
done
expect "a relative staging folder" 64 "$stage: STAGING_DIR is not an absolute path: staged" "$stage" openssl staged
expect "a staging folder with a space" 64 "$stage: STAGING_DIR holds a space or a colon: $scratch/a b" "$stage" openssl "$scratch/a b"
expect "a staging folder with a colon" 64 "$stage: STAGING_DIR holds a space or a colon: $scratch/a:b" "$stage" openssl "$scratch/a:b"
expect "one argument" 64 "usage: $stage OPENSSL_PREFIX STAGING_DIR" "$stage" openssl

# A missing archive stops the staging before it prints an environment line.
mv openssl/lib/libcrypto.a openssl/lib/kept.a
status=0
output="$("$stage" openssl "$scratch/incomplete" 2>/dev/null)" || status=$?
if [ "$status" != 0 ] && [ -z "$output" ]; then
  passed=$((passed + 1))
else
  failed=$((failed + 1))
  echo "macos_release_scripts_test failed: a missing archive: exit $status, output '$output'" >&2
fi

echo "macos_release_scripts_test: $passed passed, $failed failed"
[ "$failed" = 0 ]
