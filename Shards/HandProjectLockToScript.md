# class Shards::HandProjectLockToScript

A postinstall script such as `shards build` runs an install of its own
inside the package's installed copy. That nested install reaches the
project's install directory through the shared `lib` link, so whatever it
resolves lands next to the project's verified copies. Before the script
runs, this writes the project's locked packages as the package's
`shard.lock` and passes `--production` (frozen, no development
dependencies) through `SHARDS_OPTS`, so the nested install resolves
exactly the project's locked versions and nothing else. The shard.lock the
package ships, if any, is put back once the script has finished. Any failure
to hand or restore the lock is a `Script::Error`, so the caller's tree checks
and cleanup run on it as they do for a failing script.

## Constructors

### `new(script_owner : Package, list_of_project_packages : Array(Package))`

## Instance Methods

### `perform`

