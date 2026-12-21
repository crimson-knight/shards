# struct Shards::InstalledCopyStats::CopyRecord

The digest of one installed copy and the stats of its entries, sorted
by path as `Checksum.compute_with_stats` takes them.

## Constructors

### `new(digest : String, list_of_entry_stats : Array(EntryStat))`

### `new(pull : JSON::PullParser)`

### `new(*, __pull_for_json_serializable pull : JSON::PullParser)`

## Instance Methods

### `digest`

### `list_of_entry_stats`

