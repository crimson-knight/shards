# enum Shards::Beryl::TLS::ExtensionType

The extensions Beryl reads or writes (RFC 9846 §4.2, RFC 6066,
RFC 7301, RFC 8449). Any other value is carried as an unknown
extension and ignored where RFC 9846 allows it.

## Constants

- `ServerName` = `0_u16`
- `MaxFragmentLength` = `1_u16`
- `StatusRequest` = `5_u16`
- `SupportedGroups` = `10_u16`
- `SignatureAlgorithms` = `13_u16`
- `UseSrtp` = `14_u16`
- `Heartbeat` = `15_u16`
- `ApplicationLayerProtocolNegotiation` = `16_u16`
- `SignedCertificateTimestamp` = `18_u16`
- `ClientCertificateType` = `19_u16`
- `ServerCertificateType` = `20_u16`
- `Padding` = `21_u16`
- `ExtendedMasterSecret` = `23_u16`
- `RecordSizeLimit` = `28_u16`
- `SessionTicket` = `35_u16`
- `PreSharedKey` = `41_u16`
- `EarlyData` = `42_u16`
- `SupportedVersions` = `43_u16`
- `Cookie` = `44_u16`
- `PskKeyExchangeModes` = `45_u16`
- `CertificateAuthorities` = `47_u16`
- `OidFilters` = `48_u16`
- `PostHandshakeAuth` = `49_u16`
- `SignatureAlgorithmsCert` = `50_u16`
- `KeyShare` = `51_u16`
- `RenegotiationInfo` = `65281_u16`

## Instance Methods

### `application_layer_protocol_negotiation?`

Returns `true` if this enum value equals `ApplicationLayerProtocolNegotiation`

### `certificate_authorities?`

Returns `true` if this enum value equals `CertificateAuthorities`

### `client_certificate_type?`

Returns `true` if this enum value equals `ClientCertificateType`

### `cookie?`

Returns `true` if this enum value equals `Cookie`

### `early_data?`

Returns `true` if this enum value equals `EarlyData`

### `extended_master_secret?`

Returns `true` if this enum value equals `ExtendedMasterSecret`

### `heartbeat?`

Returns `true` if this enum value equals `Heartbeat`

### `key_share?`

Returns `true` if this enum value equals `KeyShare`

### `max_fragment_length?`

Returns `true` if this enum value equals `MaxFragmentLength`

### `oid_filters?`

Returns `true` if this enum value equals `OidFilters`

### `padding?`

Returns `true` if this enum value equals `Padding`

### `post_handshake_auth?`

Returns `true` if this enum value equals `PostHandshakeAuth`

### `pre_shared_key?`

Returns `true` if this enum value equals `PreSharedKey`

### `psk_key_exchange_modes?`

Returns `true` if this enum value equals `PskKeyExchangeModes`

### `record_size_limit?`

Returns `true` if this enum value equals `RecordSizeLimit`

### `renegotiation_info?`

Returns `true` if this enum value equals `RenegotiationInfo`

### `server_certificate_type?`

Returns `true` if this enum value equals `ServerCertificateType`

### `server_name?`

Returns `true` if this enum value equals `ServerName`

### `session_ticket?`

Returns `true` if this enum value equals `SessionTicket`

### `signature_algorithms?`

Returns `true` if this enum value equals `SignatureAlgorithms`

### `signature_algorithms_cert?`

Returns `true` if this enum value equals `SignatureAlgorithmsCert`

### `signed_certificate_timestamp?`

Returns `true` if this enum value equals `SignedCertificateTimestamp`

### `status_request?`

Returns `true` if this enum value equals `StatusRequest`

### `supported_groups?`

Returns `true` if this enum value equals `SupportedGroups`

### `supported_versions?`

Returns `true` if this enum value equals `SupportedVersions`

### `use_srtp?`

Returns `true` if this enum value equals `UseSrtp`

