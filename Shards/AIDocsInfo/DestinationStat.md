# struct Shards::AIDocsInfo::DestinationStat

The size and modification time of an installed file when Minecart last
wrote or compared it. A later install that finds the same stats on every
file of a shard skips reading and hashing them.

## Constructors

### `new(size : UInt64, modified_at_unix_seconds : Int64, modified_at_nanosecond : UInt32)`

## Class Methods

### `of(path : String) : DestinationStat | Nil`

The stats of the file at *path*, or of the file a link there points
to (an edit through the link changes those), or nil when nothing is
there or the link is dangling.

## Instance Methods

### `clone`

### `copy_with(size _size = @size, modified_at_unix_seconds _modified_at_unix_seconds = @modified_at_unix_seconds, modified_at_nanosecond _modified_at_nanosecond = @modified_at_nanosecond)`

### `modified_at_nanosecond`

### `modified_at_unix_seconds`

### `size`

