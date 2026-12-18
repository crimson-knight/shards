# enum Shards::Beryl::TLS::VerifyMode

Whether a client checks the server's certificate chain.

## Constants

- `None` = `0` -- Accept any chain (the CertificateVerify signature is still checked).
- `Peer` = `1` -- Verify the chain to the trust store and the name (the default).

## Instance Methods

### `none?`

Returns `true` if this enum value equals `None`

### `peer?`

Returns `true` if this enum value equals `Peer`

