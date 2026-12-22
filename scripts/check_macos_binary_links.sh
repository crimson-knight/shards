#!/bin/sh
# Fails when a macOS binary links a library that macOS does not ship, such as
# one from Homebrew, because it would not start on a Mac without that library.
# Fails too for a file that links nothing: every macOS binary links libSystem,
# so such a file is not one.
#
# Usage: check_macos_binary_links.sh BINARY...
set -eu

[ $# -gt 0 ] || { echo "usage: $0 BINARY..." >&2; exit 64; }

status=0
for binary in "$@"; do
  # Each library is on an indented line; the line above them names the file.
  list_of_links=$(otool -L "$binary" | sed -n 's/^[[:space:]]\{1,\}\([^[:space:]].*\) (compatibility version .*/\1/p')
  if [ -z "$list_of_links" ]; then
    echo "$binary is not a macOS binary" >&2
    status=1
    continue
  fi
  list_of_foreign_links=$(printf '%s\n' "$list_of_links" | grep -vE '^(/usr/lib/|/System/Library/)' || true)
  if [ -n "$list_of_foreign_links" ]; then
    echo "$binary links libraries macOS does not ship:" >&2
    echo "$list_of_foreign_links" >&2
    status=1
  fi
done
exit $status
