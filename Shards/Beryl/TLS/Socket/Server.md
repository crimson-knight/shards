# class Shards::Beryl::TLS::Socket::Server

The server end. With `accept: true` (the default) the handshake runs
in the constructor; with `accept: false` it runs on the first read or
write, so a server's accept loop never waits on a slow client.

## Constructors

### `new(io : IO, context : Context::Server, sync_close : Bool = false, accept : Bool = true)`

## Class Methods

### `open(io : IO, context : Context::Server, sync_close : Bool = false, &)`

## Instance Methods

### `accept`

Runs the handshake now, as `OpenSSL::SSL::Socket::Server#accept`.

### `context`

### `hostname`

The server name the client sent (SNI), or nil.

### `peer_certificate`

Beryl's server does not request client certificates.

