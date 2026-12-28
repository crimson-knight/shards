# module Shards::PackageContents

Defines the contents a Git library may omit from an installed copy.
The verified source, including this declaration, always stays complete.

## Constants

- `DECLARATION` = `".minecart-exclude"`
- `INVALID` = `"Invalid .minecart-exclude"`

## Class Methods

### `digest(source : String, expected : String | Nil, actual : String) : String`

Returns the full *source* digest only for an exact match between the
*expected* subset and *actual* copy. If any expected entry is missing,
keep the observed digest. An unchanged older full copy also verifies.

### `readable?(regular : Bool, readable : Bool, bytes : UInt64) : Bool`

Returns whether a *regular*, *readable* declaration of *bytes* bytes
could contain a permitted list, before any file contents are read.

### `retained(paths : Array(String), roots : Array(String)) : Array(String)`

Keeps entries in *paths* whose first native component is outside
*roots*. Nested matches and longer sibling names remain installed.

### `roots(directory : String) : Array(String)`

Returns the literal root names declared by the copy at *directory*.
A missing declaration gives an empty list. An invalid or unreadable
declaration raises `Shards::Error` before any root is removed.

### `trim?(git : Bool, declared : Bool, legacy : Bool, postinstall : Bool) : Bool`

Trims only a *git* source with *declared* development folders.
A *legacy* v1 digest follows links. A *postinstall* script can read
any source file. Both require a complete copy.

