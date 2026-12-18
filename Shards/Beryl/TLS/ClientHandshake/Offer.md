# class Shards::Beryl::TLS::ClientHandshake::Offer

What the client offered in a ClientHello, kept to check the server's
answers against it.

## Constructors

### `new(client_hello : Shards::Beryl::TLS::Messages::ClientHello, message : Slice(UInt8), list_of_key_exchanges : Array(Shards::Beryl::TLS::KeyExchange), session_ticket : Shards::Beryl::TLS::SessionTicket | Nil)`

## Instance Methods

### `client_hello`

### `list_of_key_exchanges`

### `list_of_key_exchanges=(list_of_key_exchanges : Array(KeyExchange))`

### `message`

### `message=(message : Bytes)`

### `session_ticket`

### `session_ticket=(session_ticket : SessionTicket | Nil)`

