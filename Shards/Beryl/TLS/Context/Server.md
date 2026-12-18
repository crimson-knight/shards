# class Shards::Beryl::TLS::Context::Server

Server settings.

```
context = Shards::Beryl::TLS::Context::Server.new
context.certificate_chain = "chain.pem"
context.private_key = "server.key"
context.alpn_protocols = ["h2", "http/1.1"]
```

## Constants

- `LARGEST_SESSION_TICKET_COUNT` = `16` -- The most tickets a server sends after one handshake.

## Constructors

### `new`

## Instance Methods

### `certificate_chain=(path : String) : String`

Reads the PEM certificate chain (leaf first) at *path*.

### `certified_key`

The chain and key the server presents.

### `certified_key=(certified_key : CertifiedKey) : CertifiedKey`

### `private_key=(path : String) : String`

Reads the PEM private key at *path* (PKCS #8, SEC 1 or PKCS #1).

### `session_ticket_count`

How many tickets the server sends after a full handshake.

### `session_ticket_count=(count : Int32) : Int32`

Sets how many tickets the server sends, from 0 (none) to
`LARGEST_SESSION_TICKET_COUNT`.

### `session_tickets_enabled?`

Whether the server sends session tickets.

### `ticket_key=(key : Bytes) : Bytes`

The 32-byte key session tickets are sealed under. Random per
context; set the same key on several processes to let them resume
each other's sessions.

### `ticket_lifetime`

The ticket lifetime the server states (and enforces).

### `ticket_lifetime=(ticket_lifetime : Time::Span)`

The ticket lifetime the server states (and enforces).

