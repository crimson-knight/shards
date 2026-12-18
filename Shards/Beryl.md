# module Shards::Beryl

Security for Amber V2.

`Shards::Beryl::Crypto` holds the cryptography: hashes, message authentication and
key derivation written in Crystal, with no C library underneath.

## Constants

- `Log` = `::Log.for(self)` -- The log source for the whole shard (`beryl`). Beryl logs with the block
- `VERSION` = `"0.2.2"`

## Types

- `Shards::Beryl::Certificates` (module)
- `Shards::Beryl::Crypto` (module)
- `Shards::Beryl::Encoding` (module)
- `Shards::Beryl::Error` (class)
- `Shards::Beryl::TLS` (module)

