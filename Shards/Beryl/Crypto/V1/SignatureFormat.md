# enum Shards::Beryl::Crypto::V1::SignatureFormat

How an ECDSA signature (r, s) is written down.

## Constants

- `DER` = `0` -- The DER `ECDSA-Sig-Value` SEQUENCE of two INTEGERs (RFC 3279 §2.2.3,
- `FixedWidth` = `1` -- r || s, each left-padded to the size of the group order (IEEE P1363),

## Instance Methods

### `der?`

Returns `true` if this enum value equals `DER`

### `fixed_width?`

Returns `true` if this enum value equals `FixedWidth`

