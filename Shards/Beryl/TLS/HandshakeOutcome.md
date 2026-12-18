# class Shards::Beryl::TLS::HandshakeOutcome

What a finished handshake hands to the connection: the suite, the
application traffic secrets, and what was negotiated.

## Constructors

### `new(cipher_suite : Shards::Beryl::TLS::CipherSuite, client_application_traffic_secret : Slice(UInt8), server_application_traffic_secret : Slice(UInt8), exporter_master_secret : Slice(UInt8), resumption_master_secret : Slice(UInt8), alpn_protocol : Nil | String, server_name : Nil | String, list_of_peer_certificates : Array(Shards::Beryl::Certificates::Certificate), resumed : Bool, peer_record_size_limit : Int32 | Nil, group : Shards::Beryl::TLS::NamedGroup | Nil)`

## Instance Methods

### `alpn_protocol`

### `cipher_suite`

### `client_application_traffic_secret`

### `exporter_master_secret`

### `group`

The negotiated group, or nil.

### `list_of_peer_certificates`

### `peer_record_size_limit`

The peer's record_size_limit, or nil when it sent none.

### `resumed?`

### `resumption_master_secret`

The resumption master secret, for the tickets a server sends or a
client receives. A server socket wipes it once its handshake (and
the tickets sent with it) ends.

### `server_application_traffic_secret`

### `server_name`

The server name the client asked for (SNI).

