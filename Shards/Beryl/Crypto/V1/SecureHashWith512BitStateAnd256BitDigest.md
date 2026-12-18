# class Shards::Beryl::Crypto::V1::SecureHashWith512BitStateAnd256BitDigest

SHA-512/256 (FIPS 180-4 §6.7): SHA-512's compression function with its
own initial state, and a digest cut to 256 bits.

```
Shards::Beryl::Crypto::V1::SHA512_256.hexdigest("abc")
# => "53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23"
```

## Constants

- `DIGEST_SIZE` = `32` -- The number of bytes in the digest.

## Instance Methods

### `digest_size`

Returns the digest output size in bytes.

