# class Shards::PolicyChecker

## Constructors

### `new(policy : Policy)`

## Instance Methods

### `check(packages : Array(Package), checksum_exempt_names = Set(String).new) : PolicyReport`

Main entry point: check all packages against all rules.
Packages named in *checksum_exempt_names* are about to record their first
checksum, so `require_checksum` does not apply to them.

### `policy`

### `report`

