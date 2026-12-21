# module Shards::Script

## Class Methods

### `run(path, command, script_name, dependency_name, env : Hash(String, String | Nil) | Nil = nil)`

Runs *command* in *path*. The script, and anything it leaves running,
can reach every installed copy through the shared `lib` link, so the
install stops remembering digests before it starts, and the install
directory's stat records stop vouching for any copy, for good.

## Types

- `Shards::Script::Error` (class)

