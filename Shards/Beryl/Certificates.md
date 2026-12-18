# module Shards::Beryl::Certificates

X.509 certificates and certificate path validation, written in Crystal.

The calls on this module use the choices Beryl recommends: the pinned
Mozilla root set, the current time and the `serverAuth` purpose.

```
chain = Shards::Beryl::Certificates.read_pem_chain(File.read("chain.pem"))
Shards::Beryl::Certificates.verify_server_chain(chain, hostname: "example.com") # => the verified path, or raises
key = Shards::Beryl::Certificates.read_private_key(File.read("server.key"))
```

`ChainVerification` takes another trust store (`TrustStore.system`,
`TrustStore.from_pem`), a validation time, a client purpose, CRLs and
limits. See `docs/certificates.md` for the profile it enforces and the
test suites behind it.

## Constants

- `Log` = `::Log.for(self)`

## Class Methods

### `read_pem_chain(text : String) : Array(Certificate)`

Reads every certificate of the PEM *text*, in order (the leaf first, as
TLS servers and `chain.pem` files hold them).

### `read_private_key(text : String) : SigningKey`

Reads the first private key in the PEM *text* (PKCS #8, SEC 1 or
PKCS #1).

### `verify_server_chain(chain : Array(Certificate), *, hostname : String, trust_store : TrustStore = TrustStore.mozilla) : Array(Certificate)`

Verifies *chain* (the leaf first, then the intermediates in any order)
for a TLS server named *hostname* (a DNS name or an IP address), against
the Mozilla root set at the current time. Returns the verified path,
leaf first, or raises `VerificationFailed`.

## Types

- `Shards::Beryl::Certificates::AuthorityKeyIdentifier` (struct)
- `Shards::Beryl::Certificates::BasicConstraints` (struct)
- `Shards::Beryl::Certificates::Certificate` (class)
- `Shards::Beryl::Certificates::CertificateRevocationList` (class)
- `Shards::Beryl::Certificates::ChainVerification` (class)
- `Shards::Beryl::Certificates::DistinguishedName` (struct)
- `Shards::Beryl::Certificates::Error` (class)
- `Shards::Beryl::Certificates::Extension` (struct)
- `Shards::Beryl::Certificates::FailureReason` (enum)
- `Shards::Beryl::Certificates::GeneralName` (struct)
- `Shards::Beryl::Certificates::KeyUsage` (enum)
- `Shards::Beryl::Certificates::MalformedCertificate` (class)
- `Shards::Beryl::Certificates::NameConstraintCheck` (class)
- `Shards::Beryl::Certificates::NameConstraints` (struct)
- `Shards::Beryl::Certificates::ObjectIdentifiers` (module)
- `Shards::Beryl::Certificates::PolicyConstraints` (struct)
- `Shards::Beryl::Certificates::PrivateKeyFile` (module)
- `Shards::Beryl::Certificates::PublicSuffixList` (module)
- `Shards::Beryl::Certificates::Purpose` (enum)
- `Shards::Beryl::Certificates::ServiceIdentity` (struct)
- `Shards::Beryl::Certificates::SignatureAlgorithm` (struct)
- `Shards::Beryl::Certificates::SigningKey` (alias)
- `Shards::Beryl::Certificates::SubjectPublicKeyInfo` (class)
- `Shards::Beryl::Certificates::TrustStore` (class)
- `Shards::Beryl::Certificates::UnsupportedKey` (class)
- `Shards::Beryl::Certificates::VerificationFailed` (class)
- `Shards::Beryl::Certificates::VerificationKey` (alias)

