# struct Shards::Beryl::Certificates::DistinguishedName::Attribute

One attribute: its type and its value element (tag and contents).

## Constructors

### `new(type : Encoding::DER::ObjectIdentifier, value : Encoding::DER::Element)`

## Instance Methods

### `clone`

### `copy_with(type _type = @type, value _value = @value)`

### `string_value`

The value's bytes when it is one of the string types a name may
use, or `nil` for any other value.

### `type`

### `value`

