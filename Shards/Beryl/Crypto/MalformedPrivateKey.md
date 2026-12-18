# class Shards::Beryl::Crypto::MalformedPrivateKey

Raised when the components of an RSA private key do not belong
together: the primes are not odd, their product is not the modulus, an
exponent or the coefficient is out of range, or a test operation with
the key does not invert under the public exponent.

