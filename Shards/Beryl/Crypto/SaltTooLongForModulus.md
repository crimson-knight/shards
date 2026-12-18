# class Shards::Beryl::Crypto::SaltTooLongForModulus

Raised when a PSS salt is too long for the modulus and hash: the
encoded message must hold the hash, the salt and 2 more bytes
(RFC 8017 §9.1.1).

