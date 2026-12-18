# class Shards::Beryl::Certificates::VerificationFailed

Raised when a certificate chain does not verify. `reason` says which
kind of check refused it and the message says which certificate and
which rule.

## Constructors

### `new(reason : FailureReason, message : String)`

## Instance Methods

### `reason`

