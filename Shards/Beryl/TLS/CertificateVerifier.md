# class Shards::Beryl::TLS::CertificateVerifier

Decides whether a peer's certificate chain is trusted, and checks the
CertificateVerify signature made with its leaf key.

`WebPkiVerifier` is the default for clients. `InsecureVerifier` skips
the chain (for tests and self-signed development servers) but still
checks the signature, so the handshake keeps its integrity against
anyone who does not hold the leaf's key.

## Class Methods

### `verify_with_key(key : Certificates::VerificationKey, scheme : SignatureScheme, content : Bytes, signature : Bytes) : Bool`

Checks *signature* with *key* under one of the TLS 1.3
CertificateVerify schemes Beryl accepts (plan §2); every other
scheme, or a key of the wrong type for it, does not verify. A SHA-1
scheme raises an `Error` with the illegal_parameter alert, naming
SHA-1, before any signature check (RFC 9155 §2).

## Instance Methods

### `verify_chain(chain : Array(Certificates::Certificate), hostname : String | Nil) : Nil`

Raises `CertificateRejected` with the alert to send when *chain*
(leaf first) is not trusted for *hostname*.

### `verify_signature(leaf : Certificates::Certificate, scheme : SignatureScheme, content : Bytes, signature : Bytes) : Bool`

Returns whether *signature* over *content* verifies under the leaf
key of *leaf* with *scheme*.

