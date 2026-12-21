# class Shards::AIDocsInfo::ShardEntry

Tracks all AI doc files installed from a single shard.

## Constructors

### `new(version : String, files : Hash(String, Shards::AIDocsInfo::FileEntry) = Hash(String, FileEntry).new, source_checksum : String | Nil = nil)`

## Instance Methods

### `files`

### `files=(files : Hash(String, FileEntry))`

### `source_checksum`

The lock checksum of the shard's source when its docs were installed;
nil when it was not known.

### `source_checksum=(source_checksum : String | Nil)`

The lock checksum of the shard's source when its docs were installed;
nil when it was not known.

### `version`

### `version=(version : String)`

