# class Shards::Beryl::TLS::Messages::MessageWriter

Writes the TLS presentation language.

## Constructors

### `new`

## Instance Methods

### `to_slice`

### `write_bytes(bytes : Bytes) : Nil`

### `write_u16(value : Int) : Nil`

### `write_u24(value : Int) : Nil`

### `write_u32(value : Int) : Nil`

### `write_u8(value : Int) : Nil`

### `write_vector16(bytes : Bytes) : Nil`

### `write_vector16`

Writes what the block writes, prefixed with its two-byte length.

### `write_vector24(bytes : Bytes) : Nil`

### `write_vector24`

Writes what the block writes, prefixed with its three-byte length.

### `write_vector8(bytes : Bytes) : Nil`

### `write_vector8`

Writes what the block writes, prefixed with its one-byte length.

