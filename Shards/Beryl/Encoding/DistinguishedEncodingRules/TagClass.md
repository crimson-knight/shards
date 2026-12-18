# enum Shards::Beryl::Encoding::DistinguishedEncodingRules::TagClass

The four tag classes of X.690 §8.1.2.2.

## Constants

- `Universal` = `0_u8`
- `Application` = `1_u8`
- `ContextSpecific` = `2_u8`
- `Private` = `3_u8`

## Instance Methods

### `application?`

Returns `true` if this enum value equals `Application`

### `context_specific?`

Returns `true` if this enum value equals `ContextSpecific`

### `private?`

Returns `true` if this enum value equals `Private`

### `universal?`

Returns `true` if this enum value equals `Universal`

