module Shards
  # Remembers the `sha256-v2:` digest of each installed copy while an install
  # runs, so the install hashes a copy once instead of at every check that
  # reads it. Outside `remember_during`, every digest is computed afresh, so a
  # long-running process (the compliance MCP server) never reports a digest
  # older than the copy.
  #
  # A copy changes during an install only when Minecart writes or removes it,
  # or when a dependency's script runs. `Package#install` forgets the digest
  # of the copy it writes, a removed copy reads as missing before its digest
  # is looked up, and `Script.run` forgets every digest, because a script can
  # reach every installed copy through the shared `lib` link. Edits made by
  # other processes during an install are outside the threat model, as they
  # are for the checks themselves.
  module InstalledCopyDigests
    @@digests_by_path = {} of String => String
    # How many `remember_during` blocks are open; digests are remembered only
    # while it is above zero.
    @@count_of_open_scopes = 0_u8
    # Counts every forget, so a digest computed while a forget ran is not
    # remembered for a copy that may have changed under it.
    @@count_of_forgets = 0_u64
    @@mutex = Mutex.new

    # Remembers digests while the block runs, and forgets them all when the
    # outermost block ends. Raises `Error` past 255 nested blocks.
    def self.remember_during(& : -> T) : T forall T
      @@mutex.synchronize do
        raise Error.new("Too many nested installs remember digests") if @@count_of_open_scopes == UInt8::MAX
        @@count_of_open_scopes += 1
      end
      begin
        yield
      ensure
        @@mutex.synchronize do
          @@count_of_open_scopes -= 1
          if @@count_of_open_scopes == 0
            @@digests_by_path.clear
            @@count_of_forgets &+= 1
          end
        end
      end
    end

    # Returns true while a `remember_during` block is open.
    def self.remembering? : Bool
      @@mutex.synchronize { @@count_of_open_scopes > 0 }
    end

    # Returns the remembered digest of the copy at *install_path*, or computes
    # it with the block and, inside `remember_during`, remembers it.
    def self.digest_of(install_path : String, & : -> String) : String
      key = File.expand_path(install_path)
      count_before = @@mutex.synchronize do
        if remembered = @@digests_by_path[key]?
          return remembered
        end
        @@count_of_forgets
      end

      digest = yield
      @@mutex.synchronize do
        if @@count_of_open_scopes > 0 && @@count_of_forgets == count_before
          @@digests_by_path[key] = digest
        end
      end
      digest
    end

    # Returns true when a digest is remembered for the copy at *install_path*.
    def self.remembered?(install_path : String) : Bool
      key = File.expand_path(install_path)
      @@mutex.synchronize { @@digests_by_path.has_key?(key) }
    end

    # Forgets the digest of the copy at *install_path*, once Minecart has
    # written that copy.
    def self.forget(install_path : String) : Nil
      key = File.expand_path(install_path)
      @@mutex.synchronize do
        @@digests_by_path.delete(key)
        @@count_of_forgets &+= 1
      end
    end

    # Forgets every remembered digest, when a script may have changed any copy.
    def self.forget_every_digest : Nil
      @@mutex.synchronize do
        @@digests_by_path.clear
        @@count_of_forgets &+= 1
      end
    end
  end
end
