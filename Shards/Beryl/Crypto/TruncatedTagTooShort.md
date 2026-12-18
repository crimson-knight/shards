# class Shards::Beryl::Crypto::TruncatedTagTooShort

Raised when a truncated authentication tag is shorter than RFC 2104 §5
allows: half the hash output, and never under 80 bits.

