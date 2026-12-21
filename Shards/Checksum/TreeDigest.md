# struct Shards::Checksum::TreeDigest

A tree's `sha256-v2:` digest, the relative paths it hashed (sorted),
and the stats of those entries taken before any of them was read (nil
where the platform keeps no stats).

## Constructors

### `new(digest : String, list_of_entry_paths : Array(String), list_of_entry_stats : Array(EntryStat) | Nil)`

## Instance Methods

### `clone`

### `copy_with(digest _digest = @digest, list_of_entry_paths _list_of_entry_paths = @list_of_entry_paths, list_of_entry_stats _list_of_entry_stats = @list_of_entry_stats)`

### `digest`

### `list_of_entry_paths`

### `list_of_entry_stats`

