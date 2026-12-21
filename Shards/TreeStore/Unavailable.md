# class Shards::TreeStore::Unavailable

Raised when the store cannot be written (a read-only or unwritable
cache); callers then check the tree out without storing it.

## Constructors

### `new(root : String, cause : IO::Error)`

