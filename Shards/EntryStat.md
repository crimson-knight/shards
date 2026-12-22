# struct Shards::EntryStat

What `lstat` reports about one entry of a source tree (a file or a
symlink), kept so a later run can tell whether the entry changed without
reading it. A write, a truncate, a `chmod`, a `utime` or a replacement by
rename all move the entry's status-change time or its inode number, and
neither can be set back by an unprivileged process. So a tree whose
entries all report the stats recorded for them still holds the bytes it
held when the stats were taken. On a file system with coarse timestamps
(HFS+ keeps whole seconds, FAT two seconds) a same-size rewrite in place
within the same tick as the recorded stats keeps all of them; that needs
local write access, which stays outside the threat model: a process that
can write the record can also write the tree.

Stats are taken on Unix only; on Windows every caller hashes the tree
instead.

## Constants

- `DIRECTORY_TYPE` = `16384_u16`
- `FILE_TYPE_MASK` = `61440_u16` -- The bits of `st_mode` this class reads, the same on every Unix.
- `OWNER_EXECUTE` = `64_u16`
- `REGULAR_TYPE` = `32768_u16`
- `SYMLINK_TYPE` = `40960_u16`

## Constructors

### `new(path : String, inode : UInt64, size : UInt64, mode : UInt16, modified_seconds : Int64, modified_nanoseconds : UInt32, changed_seconds : Int64, changed_nanoseconds : UInt32)`

### `new(pull : JSON::PullParser)`

### `new(*, __pull_for_json_serializable pull : JSON::PullParser)`

## Class Methods

### `of(relative_path : String, full_path : String) : EntryStat | Nil`

The stats of the entry at *full_path*, without following a symlink,
or nil when it is missing.

## Instance Methods

### `==(other : self)`

### `changed_nanoseconds`

### `changed_seconds`

### `directory?`

A directory, never a symlink to one.

### `hash(hasher)`

See `Object#hash(hasher)`

### `inode`

### `mode`

The file type and permission bits (`st_mode`); 16 bits on every Unix.

### `modified_nanoseconds`

### `modified_seconds`

### `owner_execute?`

The owner may execute the entry; this decides its Git-style mode in a digest.

### `path`

The entry's path relative to the tree root, with `/` separators.

### `regular_file?`

A regular file, never a symlink to one.

### `same_file_as?(other : EntryStat) : Bool`

True when *other* has the same inode, size and modification time: the
same file, even once a rename moved its status-change time.

### `size`

### `symlink?`

A symlink, whatever it points at.

