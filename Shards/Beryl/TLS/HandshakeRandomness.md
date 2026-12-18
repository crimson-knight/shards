# class Shards::Beryl::TLS::HandshakeRandomness

Where a handshake gets its random values: the hello randoms, session
ids, ephemeral keys, PSS salts, ticket nonces and ages, GREASE values.

Every value comes from `Random::Secure`. The class is open so that the
specs can replay the fixed values of RFC 8448; applications never set
it.

## Instance Methods

### `generate_p256_key`

Returns a new P-256 key.

### `generate_x25519_key`

Returns a new X25519 key.

### `random_bytes(bytesize : Int32) : Bytes`

Returns *bytesize* random bytes.

