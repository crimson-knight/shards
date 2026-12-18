# enum Shards::Beryl::Certificates::KeyUsage

Key usage bits (RFC 5280 §4.2.1.3), numbered as the RFC numbers them.

## Constants

- `DigitalSignature` = `1_u16`
- `ContentCommitment` = `2_u16`
- `KeyEncipherment` = `4_u16`
- `DataEncipherment` = `8_u16`
- `KeyAgreement` = `16_u16`
- `KeyCertificateSign` = `32_u16`
- `CrlSign` = `64_u16`
- `EncipherOnly` = `128_u16`
- `DecipherOnly` = `256_u16`
- `None` = `0_u16`
- `All` = `511_u16`

## Instance Methods

### `content_commitment?`

Returns `true` if this enum value contains `ContentCommitment`

### `crl_sign?`

Returns `true` if this enum value contains `CrlSign`

### `data_encipherment?`

Returns `true` if this enum value contains `DataEncipherment`

### `decipher_only?`

Returns `true` if this enum value contains `DecipherOnly`

### `digital_signature?`

Returns `true` if this enum value contains `DigitalSignature`

### `encipher_only?`

Returns `true` if this enum value contains `EncipherOnly`

### `key_agreement?`

Returns `true` if this enum value contains `KeyAgreement`

### `key_certificate_sign?`

Returns `true` if this enum value contains `KeyCertificateSign`

### `key_encipherment?`

Returns `true` if this enum value contains `KeyEncipherment`

### `none?`

