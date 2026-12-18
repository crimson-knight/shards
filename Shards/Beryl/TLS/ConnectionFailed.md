# class Shards::Beryl::TLS::ConnectionFailed

A TLS failure raised as an `IO::Error`, by a socket with
`Socket#is_raising_io_errors?` on. The TLS error is `tls_error` (and
`cause`).

## Constructors

### `new(tls_error : Error)`

## Instance Methods

### `alert_description`

The alert the connection sent or received.

### `tls_error`

