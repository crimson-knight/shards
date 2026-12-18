# struct Shards::Beryl::Certificates::Extension

One certificate or CRL extension as encoded (RFC 5280 §4.1): its
identifier, whether it is critical, and the DER inside its OCTET STRING.

## Constructors

### `new(identifier : Encoding::DER::ObjectIdentifier, is_critical : Bool, value : Bytes, element : Encoding::DER::Element)`

## Instance Methods

### `clone`

### `copy_with(identifier _identifier = @identifier, is_critical _is_critical = @is_critical, value _value = @value, element _element = @element)`

### `element`

### `identifier`

### `is_critical`

### `value`

