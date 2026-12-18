# class Shards::Beryl::Crypto::FaultInPrivateKeyOperation

Raised when the result of an RSA private-key operation, raised to the
public exponent, does not give back the input. A fault in the
computation (a glitch, a flipped bit in memory) would otherwise release
a value from which the primes can be computed, so nothing is released.

