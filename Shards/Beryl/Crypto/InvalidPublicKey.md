# class Shards::Beryl::Crypto::InvalidPublicKey

Raised when bytes handed in as a public key do not encode a point of the
curve, or encode one the algorithm refuses (the point at infinity, a
coordinate not below the field prime).

