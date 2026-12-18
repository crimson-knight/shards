# module Shards::Helpers

## Class Methods

### `developer_mode?`

### `exe(name)`

### `list_install_entries(install_path : String) : Set(String)`

The names in the install directory, without the regular files Minecart
itself keeps there. A folder or link carrying one of those names counts as
an entry, because it can hold code.

### `privilege_enabled?(privilege_name : String) : Bool`

### `restore_owner_access(directory : String) : Nil`

Gives the owner read, write and search access to a real directory, so what
it holds can be listed and removed. Leaves symlinks and their targets alone.

### `restore_owner_listing_access(directory : String) : Nil`

Gives the owner read and search access to a real directory, and only when it
lacks them. Listing needs nothing more, so a read-only directory keeps its mode.

### `rm_rf(path : String) : Nil`

### `rm_rf!(path : String) : Nil`

Same as `rm_rf`, and raises `PathNotRemoved` when the path is still there
afterward, so a caller can say "removed" and mean it.

### `rm_rf_children(dir : String) : Nil`

