# class Shards::Beryl::TLS::Server

Wraps a `::Socket::Server` (such as a `TCPServer`) so each accepted
connection is a `Socket::Server`, as `OpenSSL::SSL::Server` does.
`HTTP::Server#bind(server)` takes it on stock Crystal.

```
tcp_server = TCPServer.new("0.0.0.0", 8443)
http_server.bind(Shards::Beryl::TLS::Server.new(tcp_server, context))
```

## Constructors

### `new(wrapped : ::Socket::Server, context : Context::Server, sync_close : Bool = true)`

## Instance Methods

### `accept`

Accepts an incoming connection and returns the client socket.

```
require "socket"

server = TCPServer.new(2202)
while true
  socket = server.accept
  socket.puts Time.utc
  socket.close
end
```

If the server is closed after invoking this method, an `IO::Error` (closed stream) exception must be raised.

### `accept?`

Accepts an incoming connection and returns the client socket.

Returns `nil` if the server is closed after invoking this method.

```
require "socket"

server = TCPServer.new(2202)
while socket = server.accept?
  socket.puts Time.utc
  socket.close
end
```

### `close`

### `context`

### `local_address`

### `start_immediately`

Whether the handshake runs in `accept`; off by default, so the
handshake runs in the connection's own fiber on first use.

### `start_immediately=(start_immediately : Bool)`

Whether the handshake runs in `accept`; off by default, so the
handshake runs in the connection's own fiber on first use.

### `sync_close=(sync_close : Bool)`

### `sync_close?`

### `wrapped`

