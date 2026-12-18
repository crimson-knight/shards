# module Shards::Beryl::TLS::Messages::HasExtensions

What every message with extensions shares.

## Instance Methods

### `extension(type : ExtensionType) : Bytes | Nil`

Returns the contents of the extension *type*, or nil.

### `has_extension?(type : ExtensionType) : Bool`

### `list_of_extensions`

