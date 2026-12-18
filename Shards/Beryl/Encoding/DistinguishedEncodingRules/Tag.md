# struct Shards::Beryl::Encoding::DistinguishedEncodingRules::Tag

A tag: its class, whether the element is constructed, and its number.

## Constructors

### `context_specific(number : UInt32, *, is_constructed : Bool) : Tag`

`[number]` with context-specific class, as the X.509 modules write
their optional fields.

### `new(tag_class : TagClass, is_constructed : Bool, number : UInt32)`

### `universal(number : UInt32, *, is_constructed : Bool = false) : Tag`

## Instance Methods

### `clone`

### `copy_with(tag_class _tag_class = @tag_class, is_constructed _is_constructed = @is_constructed, number _number = @number)`

### `is_constructed`

### `number`

### `tag_class`

### `to_s(io : IO) : Nil`

Same as `#inspect(io)`.

