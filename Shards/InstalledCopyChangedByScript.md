# class Shards::InstalledCopyChangedByScript

A postinstall script changed the installed copy of a different package
after that copy was verified (for example a nested `shards build` that
re-installs another version of a dependency through the shared `lib` link).
The install has already removed what the script touched.

## Constructors

### `new(package_name : String, install_path : String, script_owner_name : String, expected : String, actual : String, list_of_removed_paths : Array(String))`

