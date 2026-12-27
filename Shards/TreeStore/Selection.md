# enum Shards::TreeStore::Selection

Chooses a store from the facts of one lookup. A missing writable store
belongs to this volume even during inspection, before its first writer.

## Constants

- `Home` = `0`
- `Absent` = `1`
- `Create` = `2`
- `Volume` = `3`

## Instance Methods

### `absent?`

Returns `true` if this enum value equals `Absent`

### `create?`

Returns `true` if this enum value equals `Create`

### `home?`

Returns `true` if this enum value equals `Home`

### `volume?`

Returns `true` if this enum value equals `Volume`

