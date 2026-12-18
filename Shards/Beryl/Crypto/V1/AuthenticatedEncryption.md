# class Shards::Beryl::Crypto::V1::AuthenticatedEncryption

Encryption that also proves a message is whole and came from someone who
holds the key (authenticated encryption with associated data, RFC 5116).
`ChaCha20Poly1305`, `XChaCha20Poly1305` and `AESGCM` are the ciphers; this
class is what they share.

```
cipher = Shards::Beryl::Crypto::V1::XChaCha20Poly1305.new(key)
nonce = Random::Secure.random_bytes(cipher.nonce_bytesize)
sealed = cipher.encrypt("a private note", nonce: nonce, associated_data: "note 42")
cipher.decrypt(sealed, nonce: nonce, associated_data: "note 42") # => the note's bytes
cipher.decrypt(sealed, nonce: nonce, associated_data: "note 43") # => nil
```

An encrypted message is the ciphertext followed by the authentication
tag. *associated_data* is authenticated and left readable; both sides
must supply the same bytes. A nonce must never repeat under one key.

Decryption checks the tag before it produces a single byte of plaintext:
a message that fails the check returns `nil` (or `false`) and leaves the
caller's buffer exactly as it was. The check takes the same time
whatever the key, the message and the tag hold.

`wipe` zeroes every buffer derived from the key; after it, every
encryption, decryption and tag check raises `KeyWiped`.

## Constants

- `FULL_TAG_BYTESIZE` = `16` -- The size of a full tag, in bytes, for every cipher in this shard.

## Instance Methods

### `authentic?(ciphertext_and_tag : Bytes, *, nonce : Bytes, associated_data : Bytes | String = Bytes.empty) : Bool`

Returns whether *ciphertext_and_tag* carries the right tag for *nonce*
and *associated_data*, without decrypting it. The comparison runs in
constant time.

### `decrypt(ciphertext_and_tag : Bytes, *, nonce : Bytes, associated_data : Bytes | String = Bytes.empty) : Bytes | Nil`

Returns the plaintext of *ciphertext_and_tag*, or `nil` when the
message, the nonce or the associated data is not what was encrypted.

### `decrypt(ciphertext_and_tag : Bytes, *, into plaintext : Bytes, nonce : Bytes, associated_data : Bytes | String = Bytes.empty) : Bool`

Decrypts *ciphertext_and_tag* into *plaintext*, which must be
`tag_bytesize` bytes shorter, and returns true; or returns false and
leaves *plaintext* untouched when the message fails authentication.

### `encrypt(plaintext : Bytes | String, *, nonce : Bytes, associated_data : Bytes | String = Bytes.empty) : Bytes`

Returns *plaintext* encrypted under *nonce*: the ciphertext, then the
tag.

### `encrypt(plaintext : Bytes | String, *, into ciphertext_and_tag : Bytes, nonce : Bytes, associated_data : Bytes | String = Bytes.empty) : Nil`

Encrypts *plaintext* under *nonce* into *ciphertext_and_tag*, which
must be `tag_bytesize` bytes longer than the plaintext.

### `is_wiped?`

Returns whether `wipe` has zeroed this cipher's key.

### `nonce_bytesize`

Returns the nonce size this cipher is meant to be used with, in bytes.

### `tag_bytesize`

Returns the number of bytes of tag at the end of each encrypted message.

### `wipe`

Zeroes the key and everything derived from it (round keys, hash keys)
through `SecretWiping`. The cipher cannot be used afterward: every
encryption, decryption and tag check raises `KeyWiped`.

