# enum Shards::Beryl::TLS::ContentType

The record content types (RFC 9846 §5.1).

## Constants

- `Invalid` = `0_u8`
- `ChangeCipherSpec` = `20_u8`
- `Alert` = `21_u8`
- `Handshake` = `22_u8`
- `ApplicationData` = `23_u8`

## Instance Methods

### `alert?`

Returns `true` if this enum value equals `Alert`

### `application_data?`

Returns `true` if this enum value equals `ApplicationData`

### `change_cipher_spec?`

Returns `true` if this enum value equals `ChangeCipherSpec`

### `handshake?`

Returns `true` if this enum value equals `Handshake`

### `invalid?`

Returns `true` if this enum value equals `Invalid`

