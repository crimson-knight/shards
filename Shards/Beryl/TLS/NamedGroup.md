# enum Shards::Beryl::TLS::NamedGroup

The key exchange groups Beryl uses (RFC 9846 §4.2.7). Other values are
read and skipped.

## Constants

- `Secp256r1` = `23_u16`
- `Secp384r1` = `24_u16`
- `Secp521r1` = `25_u16`
- `X25519` = `29_u16`
- `X448` = `30_u16`

## Class Methods

### `supported_value?(value : UInt16) : Bool`

Returns whether Beryl can run a key exchange on *value*.

## Instance Methods

### `secp256r1?`

Returns `true` if this enum value equals `Secp256r1`

### `secp384r1?`

Returns `true` if this enum value equals `Secp384r1`

### `secp521r1?`

Returns `true` if this enum value equals `Secp521r1`

### `x25519?`

Returns `true` if this enum value equals `X25519`

### `x448?`

Returns `true` if this enum value equals `X448`

