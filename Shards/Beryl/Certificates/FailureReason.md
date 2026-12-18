# enum Shards::Beryl::Certificates::FailureReason

Why a chain was refused. `VerificationFailed#reason` carries one.

## Constants

- `MalformedLeaf` = `0` -- The leaf itself could not be read.
- `LeafExpiredOrNotYetValid` = `1` -- The leaf is outside its validity period at the validation time.
- `LeafProfileViolation` = `2` -- The leaf breaks the profile: a CA certificate in leaf position, an
- `UsageNotAllowed` = `3` -- The leaf's extended key usage does not allow the purpose asked for.
- `NameMismatch` = `4` -- No subject alternative name of the leaf matches the name asked for.
- `NoTrustedPath` = `5` -- No path from the leaf reaches a trust anchor that satisfies every
- `BudgetExceeded` = `6` -- Path building stopped at its budget (candidates tried, signatures
- `Revoked` = `7` -- A CRL handed in revokes a certificate of the path, or a CRL that
- `TooManyCertificates` = `8` -- More certificates, or more bytes, were presented than the limits allow.
- `SignatureAlgorithmRefused` = `9` -- A certificate of the chain is signed with SHA-1 or MD5, which Beryl

## Instance Methods

### `budget_exceeded?`

Returns `true` if this enum value equals `BudgetExceeded`

### `leaf_expired_or_not_yet_valid?`

Returns `true` if this enum value equals `LeafExpiredOrNotYetValid`

### `leaf_profile_violation?`

Returns `true` if this enum value equals `LeafProfileViolation`

### `malformed_leaf?`

Returns `true` if this enum value equals `MalformedLeaf`

### `name_mismatch?`

Returns `true` if this enum value equals `NameMismatch`

### `no_trusted_path?`

Returns `true` if this enum value equals `NoTrustedPath`

### `revoked?`

Returns `true` if this enum value equals `Revoked`

### `signature_algorithm_refused?`

Returns `true` if this enum value equals `SignatureAlgorithmRefused`

### `too_many_certificates?`

Returns `true` if this enum value equals `TooManyCertificates`

### `usage_not_allowed?`

Returns `true` if this enum value equals `UsageNotAllowed`

