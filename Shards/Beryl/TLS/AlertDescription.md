# enum Shards::Beryl::TLS::AlertDescription

The alert descriptions (RFC 9846 §6).

## Constants

- `CloseNotify` = `0_u8`
- `UnexpectedMessage` = `10_u8`
- `BadRecordMac` = `20_u8`
- `RecordOverflow` = `22_u8`
- `HandshakeFailure` = `40_u8`
- `BadCertificate` = `42_u8`
- `UnsupportedCertificate` = `43_u8`
- `CertificateRevoked` = `44_u8`
- `CertificateExpired` = `45_u8`
- `CertificateUnknown` = `46_u8`
- `IllegalParameter` = `47_u8`
- `UnknownCa` = `48_u8`
- `AccessDenied` = `49_u8`
- `DecodeError` = `50_u8`
- `DecryptError` = `51_u8`
- `ProtocolVersion` = `70_u8`
- `InsufficientSecurity` = `71_u8`
- `InternalError` = `80_u8`
- `InappropriateFallback` = `86_u8`
- `UserCanceled` = `90_u8`
- `MissingExtension` = `109_u8`
- `UnsupportedExtension` = `110_u8`
- `UnrecognizedName` = `112_u8`
- `BadCertificateStatusResponse` = `113_u8`
- `UnknownPskIdentity` = `115_u8`
- `CertificateRequired` = `116_u8`
- `NoApplicationProtocol` = `120_u8`

## Instance Methods

### `access_denied?`

Returns `true` if this enum value equals `AccessDenied`

### `bad_certificate?`

Returns `true` if this enum value equals `BadCertificate`

### `bad_certificate_status_response?`

Returns `true` if this enum value equals `BadCertificateStatusResponse`

### `bad_record_mac?`

Returns `true` if this enum value equals `BadRecordMac`

### `certificate_expired?`

Returns `true` if this enum value equals `CertificateExpired`

### `certificate_required?`

Returns `true` if this enum value equals `CertificateRequired`

### `certificate_revoked?`

Returns `true` if this enum value equals `CertificateRevoked`

### `certificate_unknown?`

Returns `true` if this enum value equals `CertificateUnknown`

### `close_notify?`

Returns `true` if this enum value equals `CloseNotify`

### `decode_error?`

Returns `true` if this enum value equals `DecodeError`

### `decrypt_error?`

Returns `true` if this enum value equals `DecryptError`

### `handshake_failure?`

Returns `true` if this enum value equals `HandshakeFailure`

### `illegal_parameter?`

Returns `true` if this enum value equals `IllegalParameter`

### `inappropriate_fallback?`

Returns `true` if this enum value equals `InappropriateFallback`

### `insufficient_security?`

Returns `true` if this enum value equals `InsufficientSecurity`

### `internal_error?`

Returns `true` if this enum value equals `InternalError`

### `missing_extension?`

Returns `true` if this enum value equals `MissingExtension`

### `no_application_protocol?`

Returns `true` if this enum value equals `NoApplicationProtocol`

### `protocol_version?`

Returns `true` if this enum value equals `ProtocolVersion`

### `record_overflow?`

Returns `true` if this enum value equals `RecordOverflow`

### `unexpected_message?`

Returns `true` if this enum value equals `UnexpectedMessage`

### `unknown_ca?`

Returns `true` if this enum value equals `UnknownCa`

### `unknown_psk_identity?`

Returns `true` if this enum value equals `UnknownPskIdentity`

### `unrecognized_name?`

Returns `true` if this enum value equals `UnrecognizedName`

### `unsupported_certificate?`

Returns `true` if this enum value equals `UnsupportedCertificate`

### `unsupported_extension?`

Returns `true` if this enum value equals `UnsupportedExtension`

### `user_canceled?`

Returns `true` if this enum value equals `UserCanceled`

