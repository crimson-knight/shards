# class Shards::Beryl::TLS::Messages::MessageReader

Reads the TLS presentation language (RFC 9846 §3) from bytes, sans-IO.
Every read checks the bytes left before it indexes; a short or
overlong input raises `Error` with `decode_error`, never `IndexError`.

## Constructors

### `new(bytes : Bytes)`

## Instance Methods

### `at_end?`

### `finish`

Raises unless every byte was read.

### `offset`

### `read_bytes(count : Int32) : Bytes`

### `read_u16`

### `read_u24`

### `read_u32`

### `read_u8`

### `read_vector16(minimum : Int32 = 0) : Bytes`

Reads a vector with a two-byte length.

### `read_vector24(minimum : Int32 = 0) : Bytes`

Reads a vector with a three-byte length.

### `read_vector8(minimum : Int32 = 0) : Bytes`

Reads a vector with a one-byte length.

### `remaining`

