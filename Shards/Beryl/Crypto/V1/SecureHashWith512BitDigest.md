# class Shards::Beryl::Crypto::V1::SecureHashWith512BitDigest

SHA-512 (FIPS 180-4 §6.4): a 512-bit digest.

```
Shards::Beryl::Crypto::V1::SHA512.hexdigest("abc")
# => "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
```

## Constants

- `DIGEST_SIZE` = `64` -- The number of bytes in the digest.

## Instance Methods

### `digest_size`

Returns the digest output size in bytes.

