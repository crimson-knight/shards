# class Shards::RemoveUnusedTrees

Keeps the tree store within its limits after an install: removes every
tree unused for the given number of days, then the least recently used
ones while the store takes more than the given bytes. It also removes what
dead processes left in staging, and the lock files of trees gone for a day.

Trees this run used stay, whatever the limits. So do trees another process
holds a lock on: no pass waits for a lock. A limit of zero removes every
other tree after each install. Otherwise a pass runs once a day, and after
a tree was added, so most warm installs read one file time here.

An install that got this far has succeeded; a store that cannot be cleaned
(a read-only cache) is left alone.

## Constructors

### `new(store : TreeStore, max_days : UInt16, max_bytes : UInt64)`

## Instance Methods

### `perform`

