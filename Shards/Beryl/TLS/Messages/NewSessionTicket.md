# class Shards::Beryl::TLS::Messages::NewSessionTicket

NewSessionTicket (RFC 9846 §4.6.1).

## Constructors

### `decode(body : Bytes) : NewSessionTicket`

### `new(ticket_lifetime : UInt32, ticket_age_add : UInt32, ticket_nonce : Bytes, ticket : Bytes, list_of_extensions : Array(Extension) = [] of Extension)`

## Instance Methods

### `encode`

### `list_of_extensions`

### `ticket`

### `ticket_age_add`

### `ticket_lifetime`

### `ticket_nonce`

