# class Shards::Beryl::TLS::Socket::Client

The client end. The handshake runs in the constructor.

## Constructors

### `new(io : IO, context : Context::Client = Context::Client.new, sync_close : Bool = false, hostname : String | Nil = nil)`

*hostname* is the name (or IP address) the certificate must match
and, for a name, the SNI sent.

## Class Methods

### `open(io : IO, context : Context::Client = Context::Client.new, sync_close : Bool = false, hostname : String | Nil = nil, &)`

## Instance Methods

### `context`

### `hostname`

### `peer_certificate`

The server's leaf certificate.

### `peer_certificate_chain`

The server's chain, as it sent it.

