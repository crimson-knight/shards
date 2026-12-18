# class Shards::Beryl::Crypto::UnsupportedProcessor

Raised when code written for a processor's instructions is reached on a
processor without them. `ProcessorFeatures` decides which code runs, so
this means a fault in Beryl, not in the caller.

