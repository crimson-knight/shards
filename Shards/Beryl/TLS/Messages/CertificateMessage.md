# class Shards::Beryl::TLS::Messages::CertificateMessage

Certificate (RFC 9846 §4.4.2), X.509 entries only.

## Constructors

### `decode(body : Bytes, *, largest_count : Int32 = 10, largest_bytesize : Int32 = 65536) : CertificateMessage`

Reads the message; *largest_count* and *largest_bytesize* bound the
certificate list (plan §4).

### `new(certificate_request_context : Bytes, list_of_entries : Array(CertificateEntry))`

## Instance Methods

### `certificate_request_context`

### `encode`

### `list_of_entries`

