# class Shards::Beryl::Crypto::V1::EdwardsCurveSignaturesOverCurve25519::SigningKey

A private key: the 32-byte seed of RFC 8032 §5.1.5.

## Constructors

### `generate`

Returns a new signing key from `Random::Secure`.

### `new(seed : Bytes)`

Derives the key from a 32-byte *seed* (RFC 8032 §5.1.5).

## Instance Methods

### `finalize`

### `sign(message : Bytes | String) : Bytes`

Returns the 64-byte signature R || S of *message* (RFC 8032 §5.1.6).

### `to_slice`

Returns a copy of the 32-byte seed.

### `verification_key`

