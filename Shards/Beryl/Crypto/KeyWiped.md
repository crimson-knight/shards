# class Shards::Beryl::Crypto::KeyWiped

Raised when an authenticated cipher is used after `wipe`: its key is
gone, and a zeroed key must never seal or open a message.

