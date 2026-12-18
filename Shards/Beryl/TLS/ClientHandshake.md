# class Shards::Beryl::TLS::ClientHandshake

The client side of a TLS 1.3 handshake (RFC 9846 §2, §4), run over a
`RecordLayer`. One instance runs one handshake.

Order of events: ClientHello; at most one HelloRetryRequest and a
second ClientHello; ServerHello; EncryptedExtensions; then either
Finished (resumed) or [CertificateRequest] Certificate
CertificateVerify Finished; then the client's [Certificate] Finished.

## Constructors

### `new(record_layer : RecordLayer, context : Context::Client, hostname : String | Nil)`

## Instance Methods

### `perform`

Runs the handshake.

## Types

- `Shards::Beryl::TLS::ClientHandshake::ExtensionCodec` (alias)
- `Shards::Beryl::TLS::ClientHandshake::Offer` (class)

