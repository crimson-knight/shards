# class Shards::TreeStore

One extracted copy of each Git source tree Minecart installs, kept under
the cache and named by the tree id. A tree is extracted and hashed once;
its record then says "tree id X was verified as digest D" and lists the
stats of every entry hashed. A later run that finds every entry with its
recorded stats trusts D without reading a byte. When an entry moved, the
tree is removed and extracted again.

A Git tree id names the exact content of a tree, so the extraction of one
tree id is the same source whichever commit or tag pointed at it. The
record is as trustworthy as the Git mirror beside it in the cache: a
process with local write access can change either, and that stays outside
the threat model (see `Package#installed_copy_matches_source?`).

Layout under the store root:

- `trees/<tree id>/files/` holds the extracted tree,
- `trees/<tree id>/record.json` holds its `TreeRecord`,
- `locks/<tree id>.lock` serializes writers and keeps readers out while
  a tree is replaced,
- `staging/` holds extractions in progress, renamed into `trees/` whole.

Two Minecart processes may share the store. Readers hold a shared lock on
the tree id while they read the tree; extraction and removal hold the
exclusive lock (and the process that extracted a tree uses it under that
lock), so a reader never sees a tree half written or half gone.

## Constants

- `FORMAT_VERSION` = `1_u8`
- `TREE_ID_PATTERN` = `/\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/` -- A SHA-1 (40) or SHA-256 (64) Git object id in lowercase hex.

## Constructors

### `in_cache`

The store under the current cache path.

### `new(root : String)`

## Class Methods

### `valid_tree_id?(tree_id : String) : Bool`

### `with_temporary_tree(tree_id : String, extract : Proc(String, Nil), & : VerifiedTree -> T) : T forall T`

Extracts *tree_id* with *extract* into a temporary directory, hashes it
and yields it, for a cache the store cannot write. Nothing is kept.

## Instance Methods

### `files_path(tree_id : String) : String`

The directory holding *tree_id*'s extracted files.

### `root`

### `tree_path(tree_id : String) : String`

The directory holding *tree_id*'s files and record.

### `verified_digest(tree_id : String, extract : Proc(String, Nil)) : String`

The digest the store recorded for *tree_id* when it extracted it, after
checking that the tree still matches its record.

### `with_verified_tree(tree_id : String, extract : Proc(String, Nil), & : VerifiedTree -> T) : T forall T`

Yields the verified tree for *tree_id* while holding a lock on it: the
shared lock for a tree already stored, the exclusive lock for one this
call stored (or found stored by another process while it waited for
that lock). When the store has no tree for the id, or an entry of its tree no
longer reports its recorded stats, *extract* first writes the sources
into the empty directory it receives, and the store hashes them and
records the digest. Raises `InvalidTreeId` before touching the disk for a
malformed id; an error from *extract* leaves no tree behind.

## Types

- `Shards::TreeStore::InvalidTreeId` (class)
- `Shards::TreeStore::TreeRecord` (struct)
- `Shards::TreeStore::Unavailable` (class)
- `Shards::TreeStore::VerifiedTree` (struct)

