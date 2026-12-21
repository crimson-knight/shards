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

### `install_sources(version : Version, install_path : String)`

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

