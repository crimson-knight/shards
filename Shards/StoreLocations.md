# class Shards::StoreLocations

A report of the last default writer on each volume. Cache selection never
takes input from this file. Other tools own their own keys in the report.

## Constants

- `MAX_BYTES` = `1048576_u32`
- `REASON` = `"Git mirrors can cross volumes. APFS shares writable copies only on the volume holding the verified tree."`

## Constructors

### `new(pull : JSON::PullParser) : self`

### `new`

### `new(*, __pull_for_json_serializable pull : JSON::PullParser)`

## Class Methods

### `destination(setting : String | Nil, home : String | Nil) : String | Nil`

Returns the absolute report path from *setting* or *home*. An invalid
explicit path disables publication for this invocation.

### `publish(volume : String, trees : String, mirrors : String, environment : ENV.class = ENV) : Nil`

Reports the selected *trees* on *volume* and the path to *mirrors*
using the account and settings in *environment*.
AGENTC_STORES_FILE overrides HOME/.config/agentc/stores.json. An
unusable report leaves the install and previous contents intact.

### `with_current_lock(guard : File, lock : String, & :  -> Nil) : Nil`

Yields while *guard* exclusively owns the file still named by *lock*.
Removal, replacement or a permission change invalidates this write.

## Instance Methods

### `minecart_mirrors`

### `minecart_reason`

### `minecart_trees`

### `record(volume : String, trees : String, mirrors : String) : Bool`

Returns true if recording *trees* for *volume*, the current *mirrors*
or the placement reason changes the report.

## Types

- `Shards::StoreLocations::Rules` (module)

