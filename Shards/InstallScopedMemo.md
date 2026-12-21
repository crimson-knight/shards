# class Shards::InstallScopedMemo(V)

Values computed once per install: each key's value is kept while the
current `InstalledCopyDigests` scope lasts (inside `remember_during`,
before any script starts) and read again only under that same scope.
Outside a scope every `fetch` computes afresh and keeps nothing, so a
long-running process (the compliance MCP server) never reads an old
value.

Callers `remember` their own writes. A value another process may replace
during an install is kept with what tells it changed, and the caller
compares that at each read (see `InstalledCopyStats`).

## Instance Methods

### `fetch(key : String, & :  -> V) : V`

The value kept for *key* under the current scope, or the block's value,
kept when the scope is still the same once the block returns.

### `forget(key : String) : Nil`

Forgets the value of *key*.

### `remember(key : String, value : V) : Nil`

Keeps *value* for *key*, after the caller wrote it, when a scope is
open; otherwise keeps nothing and drops every value of the ended scope.

