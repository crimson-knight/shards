# struct Shards::MCPManager::ServerStatusInfo

## Constructors

### `new(name : String, running : Bool, pid : Int64 | Nil, transport : String, started_at : Time | Nil)`

## Instance Methods

### `name`

### `pid`

### `running`

Retains the existing status reader for callers of the original API.

### `running?`

Returns whether the server was running at the last status check.

### `started_at`

### `transport`

