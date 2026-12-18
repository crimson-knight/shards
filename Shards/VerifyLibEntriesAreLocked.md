# class Shards::VerifyLibEntriesAreLocked

`--frozen` promises that the install directory holds what the lock says and
nothing else. Every other check looks at an entry a run knows about; this
one fails on an entry the lock does not pin however it got there, on this
run or an earlier one.

## Constructors

### `new(install_path : String, list_of_locked_names : Array(String))`

## Instance Methods

### `perform`

