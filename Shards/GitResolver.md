# class Shards::GitResolver

## Class Methods

### `key`

### `normalize_key_source(key : String, source : String) : Tuple(String, String)`

## Instance Methods

### `available_releases`

### `checksum_for(version : Version) : String`

The commit's root tree id from the Git mirror, used to verify legacy
`git-tree:` lock entries. New lock entries record `sha256:` instead.

### `commit_sha1_at(ref : GitRef) : String`

### `git_url`

### `install_sources(version : Version, install_path : String) : Nil`

Writes *version*'s files to *install_path* from the tree store: as one
APFS clone of the stored tree where the volume allows it (sharing its
blocks), and as a plain copy elsewhere. The store checks each tree out
of the mirror once. *install_path* must be missing or an empty
directory.

### `install_verified_sources(version : Version, install_path : String) : String`

Writes *version*'s files to *install_path* like `install_sources` and
returns the store's `sha256-v2:` digest of the tree it copied, which the
copy has too: the destination was missing or empty.

### `latest_version_for_ref(ref : GitRef | Nil) : Version`

### `local_path`

### `matches_ref?(ref : GitRef, version : Version)`

### `parse_requirement(params : Hash(String, String)) : Requirement`

### `read_spec(version : Version) : String | Nil`

### `report_version(version : Version) : String`

### `tree_hash_for(version : Version) : String`

### `update_local_cache`

### `use_locked_version(version : Version) : Proc(Nil)`

Selects the release tag or full commit in *version* before prefetch.
Returns a callback to restore this shared resolver when the install ends.

### `verified_tree_record(version : Version) : TreeStore::TreeRecord`

The store's record of *version*'s tree: its digest and entry paths.
During an install each tree is verified once (see `InstallScopedMemo`);
later reads of the same tree id reuse that record. A Git tree id names
its content, so another process that stores the same tree id meanwhile
stores the same digest and paths; a script start ends the reuse.

### `versions_for(req : Requirement) : Array(Version)`

Returns the locked candidate without looking up a branch tip or tags
that a single-commit cache intentionally lacks.

### `with_verified_tree(version : Version, & : TreeStore::VerifiedTree -> T) : T forall T`

Yields the tree store's verified copy of *version*'s tree. The store
checks the tree out of the mirror and hashes it once per tree id; later
calls, in this run or the next, reuse its recorded digest while every
entry keeps its recorded stats. When the cache cannot be written, the
tree is checked out to a temporary directory and hashed there instead.

## Types

- `Shards::GitResolver::GitVersion` (struct)

