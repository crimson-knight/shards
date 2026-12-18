# module Shards::Beryl::Crypto::Compatibility

Algorithms kept only to read and speak formats that already exist. None of
them is the right choice for a new design, and the convenience calls on
`Shards::Beryl::Crypto` never use them.

| Alias | Class | Standard | Still needed by |
|---|---|---|---|
| `MD5` | `MessageDigest5` | RFC 1321 | PostgreSQL md5 authentication, bit-exact lock ids and cache keys |
| `SHA1` | `SecureHashAlgorithm1` | FIPS 180-4 | WebSocket handshakes, UUID v5, MySQL authentication |
| `PBKDF2(D)` | `PasswordBasedKeyDerivationFunction2(D)` | RFC 8018 | PostgreSQL SCRAM |
| `AESCBC` | `AdvancedEncryptionStandardInCipherBlockChainingMode` | FIPS 197, SP 800-38A | Amber version 1 cookies, Grant version 1 encrypted attributes |

HMAC over these hashes is `V1::HMAC(Compatibility::SHA1)` and
`V1::HMAC(Compatibility::MD5)`: the word `Compatibility` always appears
where an old algorithm is chosen.

## Types

- `Shards::Beryl::Crypto::Compatibility::AdvancedEncryptionStandardInCipherBlockChainingMode` (class)
- `Shards::Beryl::Crypto::Compatibility::AESCBC` (alias)
- `Shards::Beryl::Crypto::Compatibility::MD5` (alias)
- `Shards::Beryl::Crypto::Compatibility::MessageDigest5` (class)
- `Shards::Beryl::Crypto::Compatibility::PasswordBasedKeyDerivationFunction2(D)` (module)
- `Shards::Beryl::Crypto::Compatibility::PBKDF2` (alias)
- `Shards::Beryl::Crypto::Compatibility::SecureHashAlgorithm1` (class)
- `Shards::Beryl::Crypto::Compatibility::SHA1` (alias)

