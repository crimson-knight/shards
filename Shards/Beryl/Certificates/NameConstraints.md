# struct Shards::Beryl::Certificates::NameConstraints

Name constraints (RFC 5280 §4.2.1.10). A subtree whose `minimum` or
`maximum` field is present is noted in `has_subtree_with_bounds`, since
RFC 5280 forbids them and Beryl refuses such a constraint.

## Constructors

### `new(list_of_permitted_subtrees : Array(GeneralName) | Nil, list_of_excluded_subtrees : Array(GeneralName) | Nil, has_subtree_with_bounds : Bool)`

## Instance Methods

### `clone`

### `copy_with(list_of_permitted_subtrees _list_of_permitted_subtrees = @list_of_permitted_subtrees, list_of_excluded_subtrees _list_of_excluded_subtrees = @list_of_excluded_subtrees, has_subtree_with_bounds _has_subtree_with_bounds = @has_subtree_with_bounds)`

### `has_subtree_with_bounds`

### `list_of_excluded_subtrees`

### `list_of_permitted_subtrees`

