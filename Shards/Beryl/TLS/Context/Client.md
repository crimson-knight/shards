# class Shards::Beryl::TLS::Context::Client

Client settings.

```
context = Shards::Beryl::TLS::Context::Client.new # Mozilla roots, verify the name
socket = Shards::Beryl::TLS::Socket::Client.new(tcp_socket, context, hostname: "example.com")
```

## Constructors

### `insecure`

A client that skips certificate verification, as
`OpenSSL::SSL::Context::Client.insecure`.

## Instance Methods

### `ca_certificates=(path : String) : String`

Trusts the certificates in the PEM file at *path* instead of the
Mozilla roots, as `OpenSSL::SSL::Context#ca_certificates=`.

### `certificate_verifier`

The verifier the handshake uses: set explicitly, or chosen from
`verify_mode` and `trust_store`.

### `certificate_verifier=(verifier : CertificateVerifier) : CertificateVerifier`

### `is_middlebox_compatible=(is_middlebox_compatible : Bool)`

Whether the client uses middlebox compatibility mode (RFC 9846
Appendix D.4): a session id and a change_cipher_spec record.

### `is_middlebox_compatible?`

Whether the client uses middlebox compatibility mode (RFC 9846
Appendix D.4): a session id and a change_cipher_spec record.

### `is_sending_grease=(is_sending_grease : Bool)`

Whether GREASE values (RFC 8701) are sent.

### `is_sending_grease?`

Whether GREASE values (RFC 8701) are sent.

### `list_of_key_share_groups`

The groups the first ClientHello carries a key share for.

### `list_of_key_share_groups=(list_of_key_share_groups : Array(NamedGroup))`

The groups the first ClientHello carries a key share for.

### `list_of_signature_schemes`

The signature schemes accepted in CertificateVerify, in order.

### `list_of_signature_schemes=(list_of_signature_schemes : Array(SignatureScheme))`

The signature schemes accepted in CertificateVerify, in order.

### `session_cache`

The tickets kept for resumption.

### `session_cache=(session_cache : SessionCache)`

The tickets kept for resumption.

### `trust_store`

The roots chains are verified to; the pinned Mozilla set unless
set.

### `trust_store=(trust_store : Certificates::TrustStore) : Certificates::TrustStore`

### `use_system_trust_store`

Uses the operating system's bundle of roots.

### `verify_mode`

### `verify_mode=(mode : VerifyMode) : VerifyMode`

