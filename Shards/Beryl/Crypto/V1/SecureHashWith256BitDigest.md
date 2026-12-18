# class Shards::Beryl::Crypto::V1::SecureHashWith256BitDigest

SHA-256 (FIPS 180-4 §6.2): a 256-bit digest. This is the hash Beryl
recommends and the one `Shards::Beryl::Crypto.digest` uses.

```
Shards::Beryl::Crypto::V1::SHA256.hexdigest("abc")
# => "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

hash = Shards::Beryl::Crypto::V1::SHA256.new
hash.update("a").update("bc")
hash.final # => Bytes[186, 120, 22, ...]
```

## Constants

- `DIGEST_SIZE` = `32` -- The number of bytes in the digest.

## Instance Methods

### `digest_size`

Returns the digest output size in bytes.

