# module Shards::Beryl::Encoding

The encodings Beryl reads keys and certificates in: DER (ITU-T X.690) and
PEM (RFC 7468). Both readers are sans-IO and bounded; see
`Shards::Beryl::Encoding::DER` and `Shards::Beryl::Encoding::PEM`.

## Types

- `Shards::Beryl::Encoding::DER` (alias)
- `Shards::Beryl::Encoding::DistinguishedEncodingRules` (module)
- `Shards::Beryl::Encoding::Error` (class)
- `Shards::Beryl::Encoding::LimitExceeded` (class)
- `Shards::Beryl::Encoding::MalformedEncoding` (class)
- `Shards::Beryl::Encoding::PEM` (alias)
- `Shards::Beryl::Encoding::PrivacyEnhancedMail` (module)

