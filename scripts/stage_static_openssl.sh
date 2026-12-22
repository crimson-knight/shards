#!/bin/sh
# Stages the static archives of the OpenSSL installed at OPENSSL_PREFIX in
# STAGING_DIR, with pkg-config files that name only them and OpenSSL's
# license, and prints the environment line that makes a build link them. The
# linker prefers a dynamic library beside an archive, so the archives need a
# folder of their own.
#
# Usage: stage_static_openssl.sh OPENSSL_PREFIX STAGING_DIR
set -eu

[ $# -eq 2 ] || { echo "usage: $0 OPENSSL_PREFIX STAGING_DIR" >&2; exit 64; }
openssl_prefix=$1
staging_dir=$2

# The build splits pkg-config's output at spaces, and PKG_CONFIG_PATH at colons.
case $staging_dir in
  *[[:space:]:]*) echo "$0: STAGING_DIR holds a space or a colon: $staging_dir" >&2; exit 64 ;;
  /*) ;;
  *) echo "$0: STAGING_DIR is not an absolute path: $staging_dir" >&2; exit 64 ;;
esac

mkdir -p "$staging_dir/lib/pkgconfig"
cp "$openssl_prefix/LICENSE.txt" "$staging_dir/LICENSE.txt"
# In a sed replacement, `\`, `&` and the delimiter stand for themselves only
# after a backslash.
escaped_libdir=$(printf '%s\n' "$staging_dir/lib" | sed 's/[\\&|]/\\&/g')
for library in libssl libcrypto; do
  cp "$openssl_prefix/lib/$library.a" "$staging_dir/lib/"
  sed "s|^libdir=.*|libdir=$escaped_libdir|" "$openssl_prefix/lib/pkgconfig/$library.pc" \
    > "$staging_dir/lib/pkgconfig/$library.pc"
done
sed -n 's/^Version: /Staged OpenSSL /p' "$staging_dir/lib/pkgconfig/libssl.pc" >&2
echo "PKG_CONFIG_PATH=$staging_dir/lib/pkgconfig"
