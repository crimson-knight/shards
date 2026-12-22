# module Shards::InstalledCopyDigests

Remembers the `sha256-v2:` digest of each installed copy while an install
runs, so the install hashes a copy once instead of at every check that
reads it. Outside `remember_during`, every digest is computed afresh, so a
long-running process (the compliance MCP server) never reports a digest
older than the copy.

Before any script runs, a copy changes only when Minecart writes or
removes it: `Package#install` forgets the digest of the copy it writes,
and a removed copy reads as missing before its digest is looked up. For a
Git source whose copy's stats it just recorded (never on Windows, nor once
a dependency script has run in this `lib/`), it then remembers the digest
the tree store verified for the tree it copied. Once a
dependency's script starts, nothing is remembered for the rest of the
install (`stop_remembering`): the script can reach every installed copy
through the shared `lib` link, and a process it leaves behind can keep
writing after it exits, so every later check hashes afresh.

## Class Methods

### `current_scope`

The number of the stretch in which values may be remembered now: inside
`remember_during` before any script started. Nil outside one. The
number changes when the outermost block ends and when a script starts,
so a value kept under one number (see `InstallScopedMemo`) is never
read under another.

### `digest_of(install_path : String, & :  -> String) : String`

Returns the remembered digest of the copy at *install_path*, or computes
it with the block and, inside `remember_during` before any script,
remembers it.

### `forget(install_path : String) : Nil`

Forgets the digest of the copy at *install_path*, once Minecart has
written that copy.

### `remember_during`

Remembers digests while the block runs, and forgets them all when the
outermost block ends. Raises `Error` past 255 nested blocks.

### `remembered?(install_path : String) : Bool`

Returns true when a digest is remembered for the copy at *install_path*.

### `remembering?`

Returns true while a `remember_during` block is open and no script has
started in it.

### `stop_remembering`

Forgets every remembered digest and remembers none for the rest of the
open scope, before a dependency's script starts.

