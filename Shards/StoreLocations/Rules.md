# module Shards::StoreLocations::Rules

Publication depends only on the current writer, location and file
observations. The installer always chooses the source independently.

## Class Methods

### `automatic?(writer : Bool, explicit : Bool) : Bool`

A *writer* reports only a default selection, with no *explicit* cache.

### `current?(tree : Bool, mirrors : Bool, reason : Bool) : Bool`

An identical *tree*, *mirrors* and *reason* keep the report intact.

### `fits?(bytes : UInt32) : Bool`

The serialized *bytes* must leave room for the final newline.

### `readable?(bytes : UInt64) : Bool`

The smallest report is {}. Compare *bytes* before allocating input.

### `trusted?(kind : Bool, owned : Bool, shared_write : Bool) : Bool`

A file of the expected *kind* must be *owned* by this account and
exclude *shared_write* access for group and other users.

