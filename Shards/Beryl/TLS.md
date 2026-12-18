# module Shards::Beryl::TLS

TLS 1.3 (RFC 9846) written in Crystal, on Beryl's own cryptography.

Beryl offers `TLS_AES_128_GCM_SHA256`, `TLS_CHACHA20_POLY1305_SHA256` and
`TLS_AES_256_GCM_SHA384`, key exchange on `x25519` and `secp256r1`, and
never 0-RTT, renegotiation or compression (plan §2).

## Types

- `Shards::Beryl::TLS::AlertDescription` (enum)
- `Shards::Beryl::TLS::AlertLevel` (enum)
- `Shards::Beryl::TLS::CertificateRejected` (class)
- `Shards::Beryl::TLS::CertificateVerifier` (class)
- `Shards::Beryl::TLS::CertifiedKey` (class)
- `Shards::Beryl::TLS::CipherSuite` (enum)
- `Shards::Beryl::TLS::ClientHandshake` (class)
- `Shards::Beryl::TLS::ConnectionClosed` (class)
- `Shards::Beryl::TLS::ConnectionFailed` (class)
- `Shards::Beryl::TLS::ContentType` (enum)
- `Shards::Beryl::TLS::Context` (class)
- `Shards::Beryl::TLS::Error` (class)
- `Shards::Beryl::TLS::ExtensionType` (enum)
- `Shards::Beryl::TLS::HandshakeOutcome` (class)
- `Shards::Beryl::TLS::HandshakeRandomness` (class)
- `Shards::Beryl::TLS::HandshakeTimeout` (class)
- `Shards::Beryl::TLS::HandshakeType` (enum)
- `Shards::Beryl::TLS::HashAlgorithm` (enum)
- `Shards::Beryl::TLS::InsecureVerifier` (class)
- `Shards::Beryl::TLS::KeyExchange` (class)
- `Shards::Beryl::TLS::KeySchedule` (class)
- `Shards::Beryl::TLS::KeyUpdateRequest` (enum)
- `Shards::Beryl::TLS::Limits` (struct)
- `Shards::Beryl::TLS::Messages` (module)
- `Shards::Beryl::TLS::NamedGroup` (enum)
- `Shards::Beryl::TLS::PeerAlert` (class)
- `Shards::Beryl::TLS::ProtocolVersion` (module)
- `Shards::Beryl::TLS::PskKeyExchangeMode` (enum)
- `Shards::Beryl::TLS::RecordLayer` (class)
- `Shards::Beryl::TLS::RecordProtection` (class)
- `Shards::Beryl::TLS::SealedSessionState` (struct)
- `Shards::Beryl::TLS::Secp256r1Exchange` (class)
- `Shards::Beryl::TLS::Server` (class)
- `Shards::Beryl::TLS::ServerHandshake` (class)
- `Shards::Beryl::TLS::SessionCache` (class)
- `Shards::Beryl::TLS::SessionTicket` (struct)
- `Shards::Beryl::TLS::SignatureScheme` (enum)
- `Shards::Beryl::TLS::Socket` (class)
- `Shards::Beryl::TLS::TranscriptHash` (class)
- `Shards::Beryl::TLS::UnauthenticatedAlert` (class)
- `Shards::Beryl::TLS::VerifyMode` (enum)
- `Shards::Beryl::TLS::WebPkiVerifier` (class)
- `Shards::Beryl::TLS::X25519Exchange` (class)

