# struct Shards::Beryl::Encoding::DistinguishedEncodingRules::ObjectIdentifier

An object identifier, kept in its encoded form so comparisons and
hashing are byte comparisons.

## Constructors

### `new(encoded : Bytes)`

### `parse(dotted : String) : ObjectIdentifier`

Builds an identifier from dotted text such as "1.2.840.113549.1.1.11".
For constants written in the source, not for untrusted input.

## Instance Methods

### `==(other : ObjectIdentifier) : Bool`

### `encoded`

### `hash(hasher)`

See `Object#hash(hasher)`

### `to_s(io : IO) : Nil`

The dotted form, for messages and logs.

