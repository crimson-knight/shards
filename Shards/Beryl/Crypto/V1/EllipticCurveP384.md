# module Shards::Beryl::Crypto::V1::EllipticCurveP384

NIST P-384 (secp384r1, FIPS 186-5, SP 800-186): ECDSA verification,
with SHA-384 by default and any SHA-2 digest through `verify_digest`.
Let's Encrypt's ECDSA intermediates and ISRG Root X2 are P-384 keys, so
a TLS client needs this to check certificate chains. Signing and ECDH
on P-384 are not offered.

```
key = Shards::Beryl::Crypto::V1::P384::PublicKey.new(encoded_point)
key.verify(message, der_signature) # => true or false
```

## Types

- `Shards::Beryl::Crypto::V1::EllipticCurveP384::PublicKey` (struct)

