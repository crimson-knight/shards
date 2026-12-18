# class Shards::Beryl::Crypto::DerivedKeyTooLong

Raised when a key derivation is asked for more bytes than its standard
allows, for example more than 255 hash outputs from HKDF (RFC 5869 §2.3).

