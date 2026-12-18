# enum Shards::Beryl::TLS::PskKeyExchangeMode

The pre-shared key exchange modes (RFC 9846 §4.2.9). Beryl uses only
`PskDheKe`, so every resumed session still has forward secrecy.

## Constants

- `PskKe` = `0_u8`
- `PskDheKe` = `1_u8`

## Instance Methods

### `psk_dhe_ke?`

Returns `true` if this enum value equals `PskDheKe`

### `psk_ke?`

Returns `true` if this enum value equals `PskKe`

