# class Shards::Beryl::TLS::ServerHandshake

The server side of a TLS 1.3 handshake (RFC 9846 §2, §4), run over a
`RecordLayer`. One instance runs one handshake.

Beryl's server authenticates with its certificate (or a resumption
PSK with a fresh ECDHE exchange), never requests a client certificate,
never accepts 0-RTT data, and sends at most one HelloRetryRequest.

## Constructors

### `new(record_layer : RecordLayer, context : Context::Server)`

## Instance Methods

### `perform`

Runs the handshake. Every secret it derived and does not hand on is
wiped when it ends, and on failure the ones it would have handed on
too.

## Types

- `Shards::Beryl::TLS::ServerHandshake::ExtensionCodec` (alias)

