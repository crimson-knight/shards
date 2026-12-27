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
- `trees/<tree id>/disk_bytes` holds its size, once a removal pass or
  `minecart cache` measured it,
- `locks/<tree id>.lock` serializes writers and keeps readers out while
  a tree is replaced; its modification time is the tree's last use,
- `staging/` holds extractions in progress, renamed into `trees/` whole,
  and removed trees, renamed out of `trees/` whole before their files go,
- `removal.lock` lets one removal pass run at a time; its modification
  time is when the last complete one started (see `RemoveUnusedTrees`).

Two Minecart processes may share the store. Readers hold a shared lock on
the tree id while they read the tree; extraction and removal hold the
exclusive lock (and the process that extracted a tree uses it under that
lock), so a reader never sees a tree half written or half gone.

A lock file is deleted only under its own exclusive lock, and only
`LOCK_FILE_GRACE` after its tree went. A process that waited for a deleted
lock file holds a lock nobody else can see, so everyone who takes a lock
checks that the path still names the locked file, and otherwise starts
over. Minecart 2025.11.25.13 shares this layout without that check and
without marking uses. The grace covers it: a removal, which can take many
seconds, leaves the lock file in place, so only a .13 process that takes
the lock of a tree gone for a day in the instant its lock file is deleted
could miss a third process that wants the same tree.

## Constants

- `DISK_BLOCK_BYTES` = `4096_u64` -- The disk space one entry takes is rounded up to this many bytes, the
- `FORMAT_VERSION` = `1_u8`
- `LOCK_FILE_GRACE` = `1.day` -- How long a lock file outlives its tree.
- `MAX_KEPT_DISK_BYTES` = `1_u64 << 50` -- The largest size read back from a `disk_bytes` file, 1 PiB. No real tree
- `PASS_RUNNING_MARK` = `Time.unix(1)`
- `STAGING_ID_PATTERN` = `/\A(?:[0-9a-f]{64}|[0-9a-f]{40})/` -- A staging entry starts with its tree id; the date that follows is hex too.
- `TIME_BETWEEN_REMOVAL_PASSES` = `1.day`
- `TREE_ADDED_MARK` = `Time.unix(0)` -- Modification times of `removal.lock` that make the next pass due at once.
- `TREE_ID_PATTERN` = `/\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/` -- A SHA-1 (40) or SHA-256 (64) Git object id in lowercase hex.

## Constructors

### `in_cache(install : String = Shards.install_path, prefix : String = Shards::TREE_VOLUME_PREFIX) : TreeStore`

Selects the writable store for *install* under the mount *prefix*.

### `new(root : String)`

## Class Methods

### `in_existing_cache(install : String = Shards.install_path, prefix : String = Shards::TREE_VOLUME_PREFIX) : TreeStore | Nil`

Looks up the store for *install* under *prefix* without creating it.

### `selection(explicit : Bool, mounted : Bool, present : Bool, writable : Bool, trusted : Bool, accessible : Bool, writer : Bool, home : Bool) : Selection`

Keeps *explicit* caches and installs outside a *mounted* volume in the
user cache. Only a *trusted*, *accessible* directory can be used.
An absent entry on a *writable* mount is created only for a *writer*.

### `trusted_cache?(directory : Bool, owned : Bool, writable_by_others : Bool) : Bool`

Requires a real *directory*, *owned* by this account, with *writable_by_others* false.

### `valid_tree_id?(tree_id : String) : Bool`

### `volume_cache(install : String, explicit : Bool, prefix : String = "/Volumes/") : String | Nil`

Selects one tree cache for all installs on a mounted macOS volume.
The physical *install* path must be below *prefix*. An *explicit* cache wins.

### `with_temporary_tree(tree_id : String, extract : Proc(String, Nil), & : VerifiedTree -> T) : T forall T`

Extracts *tree_id* with *extract* into a temporary directory, hashes it
and yields it, for a cache the store cannot write. Nothing is kept.

## Instance Methods

### `disk_bytes(tree_id : String) : UInt64`

The disk space *tree_id* takes: every file, link and directory rounded
up to whole blocks. It is measured once and kept beside the record. APFS
clones in `lib/` share this space until either side changes.

### `files_path(tree_id : String) : String`

The directory holding *tree_id*'s extracted files.

### `list_stored_trees`

Every stored tree, the least recently used first.

### `list_tree_ids`

The ids of every stored tree, with or without a readable record.

### `removal_pass_due?(now : Time = Time.utc) : Bool`

True when the last complete removal pass started a day ago or more (or in
the future, by a clock that was wrong), or when a tree was added or a
pass was cut short since.

### `remove_all_abandoned_staging`

Removes what dead processes left in `staging/`. A live extraction or
removal holds its tree's exclusive lock, so its directory stays.

### `remove_idle_lock_files(now : Time = Time.utc) : Nil`

Deletes the lock files nobody used for `LOCK_FILE_GRACE` and whose tree
is gone.

### `remove_unless_used(tree : StoredTree) : Bool`

Removes *tree* unless a process holds its lock or used it after it was
listed. Returns true when the tree is gone. The tree leaves `trees/` in
one rename, so a crash leaves it whole or leaves a staging directory for
the next pass. The lock file stays, touched, for `LOCK_FILE_GRACE`: a
process waiting for this lock finds no tree and extracts it again.

### `root`

### `tree_path(tree_id : String) : String`

The directory holding *tree_id*'s files and record.

### `used_in_this_run?(tree_id : String) : Bool`

Whether this process used the tree *tree_id*.

### `verified_digest(tree_id : String, extract : Proc(String, Nil)) : String`

The digest the store recorded for *tree_id* when it extracted it, after
checking that the tree still matches its record.

### `with_removal_pass`

Yields as the only removal pass on this store, or returns at once when
another process runs one: two at a time would each make room for the
same bytes and remove too much. The pass is recorded once it is
complete, unless a tree was added meanwhile.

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
- `Shards::TreeStore::Selection` (enum)
- `Shards::TreeStore::StoredTree` (struct)
- `Shards::TreeStore::TreeRecord` (struct)
- `Shards::TreeStore::Unavailable` (class)
- `Shards::TreeStore::VerifiedTree` (struct)

