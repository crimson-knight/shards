#!/bin/sh
# Fails when a macOS binary links a library that macOS does not ship, such as
# one from Homebrew, because it would not start on a Mac without that library.
#
# Usage: check_macos_binary_links.sh BINARY...
set -eu

[ $# -gt 0 ] || { echo "usage: $0 BINARY..." >&2; exit 64; }

status=0
for binary in "$@"; do
  list_of_links=$(otool -L "$binary")
  list_of_foreign_links=$(printf '%s\n' "$list_of_links" | sed 1d | awk '$1 !~ "^(/usr/lib/|/System/Library/)" { print $1 }')
  if [ -n "$list_of_foreign_links" ]; then
    echo "$binary links libraries macOS does not ship:" >&2
    echo "$list_of_foreign_links" >&2
    status=1
  fi
done
exit $status
