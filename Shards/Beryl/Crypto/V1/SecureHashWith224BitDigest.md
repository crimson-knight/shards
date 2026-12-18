# class Shards::Beryl::Crypto::V1::SecureHashWith224BitDigest

SHA-224 (FIPS 180-4 §6.3): SHA-256's compression function with its own
initial state, and a digest cut to 224 bits.

```
Shards::Beryl::Crypto::V1::SHA224.hexdigest("abc")
# => "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7"
```

## Constants

- `DIGEST_SIZE` = `28` -- The number of bytes in the digest.

## Instance Methods

### `digest_size`

Returns the digest output size in bytes.

