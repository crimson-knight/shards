# enum Shards::Beryl::Certificates::Purpose

What the leaf certificate is to be used for: the extended key usage
a chain must allow (RFC 5280 §4.2.1.12).

## Constants

- `ServerAuthentication` = `0` -- A TLS server (`id-kp-serverAuth`).
- `ClientAuthentication` = `1` -- A TLS client (`id-kp-clientAuth`).

## Instance Methods

### `client_authentication?`

Returns `true` if this enum value equals `ClientAuthentication`

### `object_identifier`

### `server_authentication?`

Returns `true` if this enum value equals `ServerAuthentication`

