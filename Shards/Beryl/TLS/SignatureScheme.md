# enum Shards::Beryl::TLS::SignatureScheme

The signature schemes of RFC 9846 §4.2.3 that Beryl offers or reads.

## Constants

- `RsaPkcs1Sha256` = `1025_u16`
- `RsaPkcs1Sha384` = `1281_u16`
- `RsaPkcs1Sha512` = `1537_u16`
- `EcdsaSecp256r1Sha256` = `1027_u16`
- `EcdsaSecp384r1Sha384` = `1283_u16`
- `EcdsaSecp521r1Sha512` = `1539_u16`
- `RsaPssRsaeSha256` = `2052_u16`
- `RsaPssRsaeSha384` = `2053_u16`
- `RsaPssRsaeSha512` = `2054_u16`
- `Ed25519` = `2055_u16`
- `Ed448` = `2056_u16`
- `RsaPssPssSha256` = `2057_u16`
- `RsaPssPssSha384` = `2058_u16`
- `RsaPssPssSha512` = `2059_u16`
- `RsaPkcs1Sha1` = `513_u16`
- `EcdsaSha1` = `515_u16`

## Instance Methods

### `ecdsa_secp256r1_sha256?`

Returns `true` if this enum value equals `EcdsaSecp256r1Sha256`

### `ecdsa_secp384r1_sha384?`

Returns `true` if this enum value equals `EcdsaSecp384r1Sha384`

### `ecdsa_secp521r1_sha512?`

Returns `true` if this enum value equals `EcdsaSecp521r1Sha512`

### `ecdsa_sha1?`

Returns `true` if this enum value equals `EcdsaSha1`

### `ed25519?`

Returns `true` if this enum value equals `Ed25519`

### `ed448?`

Returns `true` if this enum value equals `Ed448`

### `rsa_pkcs1_sha1?`

Returns `true` if this enum value equals `RsaPkcs1Sha1`

### `rsa_pkcs1_sha256?`

Returns `true` if this enum value equals `RsaPkcs1Sha256`

### `rsa_pkcs1_sha384?`

Returns `true` if this enum value equals `RsaPkcs1Sha384`

### `rsa_pkcs1_sha512?`

Returns `true` if this enum value equals `RsaPkcs1Sha512`

### `rsa_pss_pss_sha256?`

Returns `true` if this enum value equals `RsaPssPssSha256`

### `rsa_pss_pss_sha384?`

Returns `true` if this enum value equals `RsaPssPssSha384`

### `rsa_pss_pss_sha512?`

Returns `true` if this enum value equals `RsaPssPssSha512`

### `rsa_pss_rsae_sha256?`

Returns `true` if this enum value equals `RsaPssRsaeSha256`

### `rsa_pss_rsae_sha384?`

Returns `true` if this enum value equals `RsaPssRsaeSha384`

### `rsa_pss_rsae_sha512?`

Returns `true` if this enum value equals `RsaPssRsaeSha512`

