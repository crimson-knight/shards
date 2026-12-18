# class Shards::Beryl::TLS::Messages::ServerHello

ServerHello and HelloRetryRequest (RFC 9846 §4.1.3, §4.1.4).

## Constructors

### `decode(body : Bytes) : ServerHello`

### `new(random : Bytes, legacy_session_id_echo : Bytes, cipher_suite : UInt16, list_of_extensions : Array(Extension))`

## Instance Methods

### `cipher_suite`

### `cipher_suite=(cipher_suite : UInt16)`

### `encode`

### `hello_retry_request?`

### `legacy_compression_method`

### `legacy_compression_method=(legacy_compression_method : UInt8)`

### `legacy_session_id_echo`

### `legacy_session_id_echo=(legacy_session_id_echo : Bytes)`

### `legacy_version`

### `legacy_version=(legacy_version : UInt16)`

### `list_of_extensions`

### `list_of_extensions=(list_of_extensions : Array(Extension))`

### `random`

### `random=(random : Bytes)`

