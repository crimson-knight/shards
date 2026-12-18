# class Shards::ScriptLeftPathsBehind

Cleanup after a postinstall script could not remove what the script touched.
Nothing is reported as removed that is still there.

## Constructors

### `new(script_owner_name : String, list_of_stuck_paths : Array(String), list_of_removed_paths : Array(String))`

