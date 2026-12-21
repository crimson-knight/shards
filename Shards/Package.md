# class Shards::Package

## Constructors

### `new(name : String, resolver : Shards::Resolver, version : Shards::Version, is_override : Bool = false, checksum : String | Nil = nil)`

## Instance Methods

### `==(other : self)`

Returns `true` if this reference is the same as *other*. Invokes `same?`.

### `checksum`

### `checksum=(checksum : String | Nil)`

### `compute_checksum`

The checksum of the installed copy, computed with the algorithm of the
recorded checksum so any lock entry can be compared with it. A legacy
`git-tree:` entry is checked against the Git mirror's tree id instead.

### `computed_checksum`

The current (`sha256-v2:`) checksum over the installed files. Callers
record it right after installation, before any postinstall script can
change the directory. During an install the digest is computed once and
reused until `#install` writes this copy again or a script runs (see
`InstalledCopyDigests`). A missing copy returns nil.

### `discard_installation`

Removes the installed copy together with its `.shards.info` entry and its
postinstall record, so the next install fetches, verifies and builds it
again instead of reusing what a failed run left behind. Raises
`PathNotRemoved` when the copy is still there. The removal runs even when
a record fails to write, so a failed save cannot leave the copy behind.

### `find_executable_file(install_path, name)`

### `first_verified_digest`

The `sha256-v2:` digest of the installed copy when it was first verified
in this run; scripts may run only while the copy still matches it.

### `first_verified_digest=(first_verified_digest : String | Nil)`

The `sha256-v2:` digest of the installed copy when it was first verified
in this run; scripts may run only while the copy still matches it.

### `install`

### `install_executables`

### `install_path`

### `installed?`

### `installed_copy_in_place?`

True while the installed copy is where an install put it: a real directory
for a fetched package, and a live link for a path dependency.

### `installed_copy_matches_source?`

True when the installed copy matches a fresh copy of this version
(for a Git source, the tree store's verified tree)
under the `sha256-v2:` entry rules (mode, bytes, symlinks by link text;
a real top-level `lib/` included). Callers first verify the lock entry
against that copy under the entry's own rules. A package whose
source declares a postinstall script may also hold files the source
does not have (its script's output); every other installed copy is
compared against the whole checkout. VCS metadata directories and the
`lib` link Minecart writes are skipped on both sides. This is a
best-effort check: local write access is outside the threat model.
That covers the cache (the Git mirror and the tree store, whose records
are trusted while their entries keep their stats) and `lib/.shards.stats`
(trusted only while no dependency script has ever run here; see
`#stats_may_vouch?`).

### `installed_spec`

The installed copy's manifest, for commands that only report on what is
installed (`list`, `check`, `licenses`, `sbom`, `compliance-report`).
Nothing that decides what runs or what is locked reads it.

### `is_override`

### `name`

### `postinstall(list_of_project_packages : Array(Package)) : Bool`

Runs the postinstall script when it is due. Returns true when a script ran
(callers then check what it may have changed), false otherwise. The
script gets the project's locked packages for any install it runs.

### `pristine_checksum`

The current (`sha256-v2:`) checksum of the files a fresh install of this
version writes, so postinstall output in the installed copy never enters
the checksum. A Git source's digest comes from the tree store, which
hashes each tree once; other sources are written to a temporary
directory and hashed there. Path dependencies are hashed where they are,
because their source is the directory itself.

### `report_version`

### `resolver`

### `run_script(name, skip)`

### `source_checksum_like(expected : String) : String | Nil`

The checksum of a fresh install of this version, computed with the
algorithm that produced *expected*, so a lock entry of any kind can be
compared with the source it names.

### `spec`

The manifest of this version as its source (the resolver) has it. An
installed copy can be edited, so whether a package has scripts, what it
depends on and what it installs are always read from here.

### `to_s(io)`

### `to_yaml(builder)`

### `version`

