# class Shards::LibEntryAddedByScript

A postinstall script created an entry in the install directory that is
outside its own copy and that the lock does not pin (for example a nested
install that adds a dependency of its own). The install has already removed it.

## Constructors

### `new(entry_path : String, script_owner_name : String, list_of_removed_paths : Array(String))`

