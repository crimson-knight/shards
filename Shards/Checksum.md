# module Shards::Checksum

Directory digests recorded as `shard.lock` checksums.

`sha256-v2:` (written now) hashes a shard's source tree entry by entry:
each entry's Git-style mode (regular file, executable file, or symlink), its
path, and its bytes. A symlink's bytes are its link text; links are never
followed, the way Git records them, so a link to an absolute path or outside
the shard is pinned by where it points, not by what it points at. A real
top-level `lib/` directory, and a top-level `lib` link to any other target,
is hashed like any other entry. Left out are VCS metadata and a top-level
`lib` link to INSTALLED_LIB_LINK_TARGET: the link `Package#install` writes
into every installed copy that has no `lib` of its own. A source that ships
that exact link installs to the same files as one that does not, so the
two hash alike; installed copies and fresh checkouts then compare equal.

`sha256:` (legacy v1) is the digest Minecart 2025.11.25.8 and earlier wrote.
It skipped a top-level `lib/` and symlinked directories, and followed live
file links. Existing entries are still verified with exactly those rules so
current lock files keep installing; `minecart lock --update-checksums` and
`minecart update` verify them and record `sha256-v2:` instead.

## Constants

- `EXCLUDED_DIRS` = `{".git", ".hg", ".fossil", ".fslckout", "_FOSSIL_"}`
- `INSTALLED_LIB_LINK_TARGET` = `File.join((Path.new(INSTALL_DIR)).parts.map do ".." end)` -- Target of the `lib` link `Package#install` writes from a shard to the
- `LEGACY_SHA256_PREFIX` = `"sha256:"`
- `PREFIX` = `"sha256-v2:"`

## Class Methods

### `compute(path : String) : String`

The current (`sha256-v2:`) digest of the source tree at *path*.

### `compute_entries(path : String, list_of_relative_paths : Array(String)) : String | Nil`

The `sha256-v2:` digest of just *list_of_relative_paths* under *path*,
or nil when one of them is missing. Comparing it with the digest of a
fresh checkout tells whether every source file is unchanged in an
installed copy that also holds postinstall output.

### `compute_legacy_sha256(path : String) : String`

The legacy (`sha256:`) digest, computed with its original rules, so a
lock entry written by an earlier Minecart can still be verified.

### `compute_like(expected : String, path : String) : String`

Computes the digest of *path* with the algorithm that produced *expected*.

### `compute_with_stats(path : String) : TreeDigest`

The `sha256-v2:` digest of the tree at *path* with its entry paths and
their stats. Each stat is taken before the entry is read, so an entry
written while it is hashed no longer matches its recorded stat.

### `current?(checksum : String) : Bool`

### `entries_unchanged?(path : String, list_of_stats : Array(EntryStat)) : Bool`

True when the tree at *path* holds exactly the entries of
*list_of_stats* (sorted by path, as `compute_with_stats` records them),
and each still reports its recorded stats. Entries `compute` skips are
skipped here too. Always false on a platform that keeps no stats.

### `entry_paths(path : String) : Array(String)`

The relative paths `compute` hashes under *path*.

### `entry_stats(path : String) : Array(EntryStat) | Nil`

The stats of the entries `compute` hashes under *path*, sorted by path,
without reading any of them; nil where the platform keeps no stats.

### `legacy?(checksum : String) : Bool`

True for an entry an earlier Minecart wrote (`git-tree:` or v1 `sha256:`).

### `legacy_sha256?(checksum : String) : Bool`

### `verify(path : String, expected : String) : Bool`

## Types

- `Shards::Checksum::TreeDigest` (struct)

