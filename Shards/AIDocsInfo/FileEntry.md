# class Shards::AIDocsInfo::FileEntry

Represents a single tracked file with dual checksums.

## Constructors

### `new(upstream_checksum : String, installed_checksum : String, destination_stat : DestinationStat | Nil = nil)`

## Instance Methods

### `destination_stat`

Nil when the entry was written by a Minecart that did not record stats,
or after `minecart ai-docs reset` restored the file.

### `destination_stat=(destination_stat : DestinationStat | Nil)`

Nil when the entry was written by a Minecart that did not record stats,
or after `minecart ai-docs reset` restored the file.

### `installed_checksum`

### `installed_checksum=(installed_checksum : String)`

### `upstream_checksum`

### `upstream_checksum=(upstream_checksum : String)`

### `user_modified?`

Returns `true` if the installed file differs from the upstream version,
indicating the user has made local modifications.

