# class Shards::Beryl::Crypto::V1::SecureHashWith384BitDigest

SHA-384 (FIPS 180-4 §6.5): SHA-512's compression function with its own
initial state, and a digest cut to 384 bits.

```
Shards::Beryl::Crypto::V1::SHA384.hexdigest("abc")
# => "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7"
```

## Constants

- `DIGEST_SIZE` = `48` -- The number of bytes in the digest.

## Instance Methods

### `digest_size`

Returns the digest output size in bytes.

