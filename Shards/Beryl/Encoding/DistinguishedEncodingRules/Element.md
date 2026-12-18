# struct Shards::Beryl::Encoding::DistinguishedEncodingRules::Element

One element read from the input: its tag, its contents, and the whole
encoding (tag, length and contents), which signatures and name
comparisons need byte for byte.

## Constructors

### `new(tag : Tag, content : Bytes, encoded : Bytes, offset : Int32)`

## Instance Methods

### `content`

### `content_offset`

The offset of the first content byte from the start of the
outermost input.

### `encoded`

### `offset`

The offset of the element from the start of the outermost input.

### `tag`

