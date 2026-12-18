# struct Shards::Beryl::Encoding::DistinguishedEncodingRules::Limits

The bounds a reader holds every input to. Defaults follow the plan's
limits for untrusted ASN.1: nesting no deeper than 32 and one input
no larger than 64 KiB.

## Constructors

### `new(*, largest_nesting_depth : Int32 = 32, largest_input_bytesize : Int32 = 65536)`

## Instance Methods

### `largest_input_bytesize`

### `largest_nesting_depth`

