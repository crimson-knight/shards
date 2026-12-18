# class Shards::Beryl::TLS::Messages::ClientHello

ClientHello (RFC 9846 §4.1.2).

## Constructors

### `decode(body : Bytes) : ClientHello`

### `new(random : Bytes, legacy_session_id : Bytes, list_of_cipher_suites : Array(UInt16), list_of_extensions : Array(Extension))`

## Class Methods

### `binder_prefix_bytesize(message : Bytes, binders : Array(Bytes)) : Int32`

The size of the message, header included, up to the binders of its
pre_shared_key extension (the part a PSK binder covers, §4.2.11.2).
The extension is last, so its binders list closes the message.

## Instance Methods

### `encode`

Returns the whole message, header included.

### `legacy_compression_methods`

### `legacy_compression_methods=(legacy_compression_methods : Bytes)`

### `legacy_session_id`

### `legacy_session_id=(legacy_session_id : Bytes)`

### `legacy_version`

### `legacy_version=(legacy_version : UInt16)`

### `list_of_cipher_suites`

### `list_of_cipher_suites=(list_of_cipher_suites : Array(UInt16))`

### `list_of_extensions`

### `list_of_extensions=(list_of_extensions : Array(Extension))`

### `random`

### `random=(random : Bytes)`

