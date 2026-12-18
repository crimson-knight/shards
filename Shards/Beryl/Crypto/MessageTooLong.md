# class Shards::Beryl::Crypto::MessageTooLong

Raised when a message grows past the length its hash function can encode
(2^61 - 1 bytes for the hashes in this shard).

