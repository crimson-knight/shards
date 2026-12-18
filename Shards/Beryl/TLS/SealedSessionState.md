# struct Shards::Beryl::TLS::SealedSessionState

What a server seals into a session ticket, and reads back when a client
offers it (RFC 9846 §4.6.1, §4.2.11). The server keeps no state: the
ticket is XChaCha20-Poly1305 under the context's ticket key.

## Constants

- `ASSOCIATED_DATA` = `"beryl tls13 session ticket"` -- Authenticated with every ticket, so a ticket key used elsewhere
- `FORMAT_VERSION` = `1_u8` -- A version byte at the front, so a later format can coexist.
- `LONGEST_LIFETIME_SECONDS` = `604800_u32` -- The longest lifetime RFC 9846 §4.6.1 allows: seven days.

## Constructors

### `new(cipher_suite : Shards::Beryl::TLS::CipherSuite, resumption_pre_shared_key : Slice(UInt8), issued_at_unix_milliseconds : Int64, lifetime_seconds : UInt32, ticket_age_add : UInt32, alpn_protocol : Nil | String, server_name : Nil | String)`

## Class Methods

### `open(ticket : Bytes, ticket_key : Bytes) : SealedSessionState | Nil`

Returns the state sealed in *ticket*, or nil for a ticket this key
did not seal or that does not parse.

## Instance Methods

### `alpn_protocol`

### `cipher_suite`

### `issued_at_unix_milliseconds`

### `lifetime_seconds`

### `resumption_pre_shared_key`

### `seal(ticket_key : Bytes) : Bytes`

Returns the sealed ticket.

### `server_name`

### `ticket_age_add`

