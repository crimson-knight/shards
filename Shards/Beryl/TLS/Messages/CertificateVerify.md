# class Shards::Beryl::TLS::Messages::CertificateVerify

CertificateVerify (RFC 9846 §4.4.3).

## Constructors

### `decode(body : Bytes) : CertificateVerify`

### `new(signature_scheme_value : UInt16, signature : Bytes)`

## Class Methods

### `signed_content(transcript_digest : Bytes, *, is_server : Bool) : Bytes`

The bytes a CertificateVerify signs: 64 spaces, the context string, a
zero byte and the transcript hash (§4.4.3).

## Instance Methods

### `encode`

### `signature`

### `signature_scheme_value`

