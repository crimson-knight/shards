# enum Shards::Beryl::TLS::HandshakeType

The handshake message types (RFC 9846 §4). `MessageHash` stands in
for the first ClientHello in the transcript after a HelloRetryRequest
(§4.4.1).

## Constants

- `ClientHello` = `1_u8`
- `ServerHello` = `2_u8`
- `NewSessionTicket` = `4_u8`
- `EndOfEarlyData` = `5_u8`
- `EncryptedExtensions` = `8_u8`
- `Certificate` = `11_u8`
- `CertificateRequest` = `13_u8`
- `CertificateVerify` = `15_u8`
- `Finished` = `20_u8`
- `KeyUpdate` = `24_u8`
- `MessageHash` = `254_u8`

## Instance Methods

### `certificate?`

Returns `true` if this enum value equals `Certificate`

### `certificate_request?`

Returns `true` if this enum value equals `CertificateRequest`

### `certificate_verify?`

Returns `true` if this enum value equals `CertificateVerify`

### `client_hello?`

Returns `true` if this enum value equals `ClientHello`

### `encrypted_extensions?`

Returns `true` if this enum value equals `EncryptedExtensions`

### `end_of_early_data?`

Returns `true` if this enum value equals `EndOfEarlyData`

### `finished?`

Returns `true` if this enum value equals `Finished`

### `key_update?`

Returns `true` if this enum value equals `KeyUpdate`

### `message_hash?`

Returns `true` if this enum value equals `MessageHash`

### `new_session_ticket?`

Returns `true` if this enum value equals `NewSessionTicket`

### `server_hello?`

Returns `true` if this enum value equals `ServerHello`

