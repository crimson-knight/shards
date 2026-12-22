# class Shards::InstalledCopyStats

The stats of every entry of each installed copy, kept beside the copies in
`lib/.shards.stats` together with the `sha256-v2:` digest the copy had
when the stats were taken. A later install that finds every entry of a
copy with its recorded stats (and no entry added or removed) reads the
digest from here instead of hashing the copy again; any other copy is
hashed in full and its record replaced. `Package` decides when a record
may vouch for a copy: during an install, before any script started in it,
and only while no dependency script has ever run in this install
directory (a script, or a process it leaves running, could rewrite both a
copy and this file). The file itself keeps that fact: `Script.run` marks
it before any dependency script starts, and nothing clears the mark.

A record is written only right after a full hash of the copy, so the
first install after the one that wrote a copy hashes it once. Changing an
entry moves its status-change time or inode, which no unprivileged process
can set back, so a stale record never matches; a process with local write
access could rewrite the record itself, which stays outside the threat
model like the cache.

During an install (see `InstallScopedMemo`) the parsed file is kept with
the file's own stats, and with every write this process makes, instead of
parsed again by each package's checks. Each read compares the file's
stats first: a file another process wrote meanwhile (a second install
whose script marked it) is read again, so a mark in place before a read
is kept. A mark written while this process is replacing the file can
still be overwritten; #62 tracks closing that window. A script start ends
the keeping; on Windows, which keeps no stats, every read parses the file.

## Constants

- `FILENAME` = `INSTALLED_COPY_STATS_FILENAME`
- `FORMAT_VERSION` = `1_u8`

## Constructors

### `in_install_path`

The records of the current install directory.

### `new(path : String)`

## Instance Methods

### `a_dependency_script_has_run?`

True once any dependency script has started in this install directory
(see `#record_that_a_dependency_script_runs`). An unreadable file reads
as true, so a damaged record never lets stats vouch.

### `digest_if_unchanged(name : String, install_path : String) : String | Nil`

The recorded digest of the copy of *name* at *install_path* while every
entry still reports its recorded stats; nil when there is no record or
the copy changed.

### `forget(name : String) : Nil`

Drops the record of *name*, once its copy is removed or rewritten.

### `path`

### `record(name : String, digest : String, list_of_entry_stats : Array(EntryStat) | Nil) : Nil`

Records *digest* for the copy of *name* with *list_of_entry_stats*, or
drops its record when the platform keeps no stats.
Nothing is recorded once a dependency script has run here. A record only
spares a later install a full hash, so one that cannot be saved (a
read-only `lib/`, a full disk) is skipped, and the copy is hashed again
next time. An older record left in its place vouches only for the entries
it lists, as ever.

### `record_that_a_dependency_script_runs`

Records, before a dependency script starts, that one has run here, and
drops every copy record: the script, or a process it leaves running,
can change any copy and this file. Stats never vouch here again. Raises
when the mark cannot be saved, so no script starts without it.

## Types

- `Shards::InstalledCopyStats::CopyRecord` (struct)

