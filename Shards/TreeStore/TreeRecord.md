# struct Shards::TreeStore::TreeRecord

What the store knows about one extracted tree.

## Constructors

### `new(tree_id : String, digest : String, list_of_entry_paths : Array(String), list_of_entry_stats : Array(EntryStat) | Nil, format_version : UInt8 = FORMAT_VERSION)`

### `new(pull : JSON::PullParser)`

### `new(*, __pull_for_json_serializable pull : JSON::PullParser)`

## Instance Methods

### `digest`

The `sha256-v2:` digest of the extracted files.

### `format_version`

### `list_of_entry_paths`

The relative paths the digest covers, sorted.

### `list_of_entry_stats`

The stats of those entries when they were hashed; nil on a platform
that keeps none, where the tree is hashed again on every use.

### `tree_id`

