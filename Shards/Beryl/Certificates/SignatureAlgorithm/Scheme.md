# enum Shards::Beryl::Certificates::SignatureAlgorithm::Scheme

The signature schemes Beryl verifies.

## Constants

- `RsaPkcs1` = `0`
- `RsaPss` = `1`
- `Ecdsa` = `2`
- `Ed25519` = `3`
- `Unsupported` = `4` -- An algorithm Beryl does not verify: SHA-1 or MD5 signatures, DSA,

## Instance Methods

### `ecdsa?`

Returns `true` if this enum value equals `Ecdsa`

### `ed25519?`

Returns `true` if this enum value equals `Ed25519`

### `rsa_pkcs1?`

Returns `true` if this enum value equals `RsaPkcs1`

### `rsa_pss?`

Returns `true` if this enum value equals `RsaPss`

### `unsupported?`

Returns `true` if this enum value equals `Unsupported`

