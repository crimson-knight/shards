# class Shards::Beryl::TLS::Error

The base of every TLS error. `alert_description` is the alert the
connection sends (or, for `PeerAlert`, received) when it fails.

## Constructors

### `new(message : String, alert_description : AlertDescription = AlertDescription::InternalError)`

## Instance Methods

### `alert_description`

