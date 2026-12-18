# class Shards::Beryl::TLS::UnauthenticatedAlert

An alert that arrived in plaintext while the connection already had
keys. Nothing authenticates it, so it may come from anyone on the path
rather than the peer; it still ends the handshake, as any alert there
would.

