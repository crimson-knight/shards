module Shards
  # Remembers the `sha256-v2:` digest of each installed copy while an install
  # runs, so the install hashes a copy once instead of at every check that
  # reads it. Outside `remember_during`, every digest is computed afresh, so a
  # long-running process (the compliance MCP server) never reports a digest
  # older than the copy.
  #
  # Before any script runs, a copy changes only when Minecart writes or
  # removes it: `Package#install` forgets the digest of the copy it writes,
  # and a removed copy reads as missing before its digest is looked up. For a
  # Git source whose copy's stats it just recorded (never on Windows, nor once
  # a dependency script has run in this `lib/`), it then remembers the digest
  # the tree store verified for the tree it copied. Once a
  # dependency's script starts, nothing is remembered for the rest of the
  # install (`stop_remembering`): the script can reach every installed copy
  # through the shared `lib` link, and a process it leaves behind can keep
  # writing after it exits, so every later check hashes afresh.
  module InstalledCopyDigests
    @@digests_by_path = {} of String => String
    # How many `remember_during` blocks are open; digests are remembered only
    # while it is above zero.
    @@count_of_open_scopes = 0_u8
    # Counts every forget, so a digest computed while a forget ran is not
    # remembered for a copy that may have changed under it.
    @@count_of_forgets = 0_u64
    # True once a script started in the open scope; cleared when the
    # outermost `remember_during` block ends.
    @@stopped = false
    # Counts every outermost scope that ended and every script start, so each
    # stretch in which values may be remembered has its own number.
    @@count_of_scope_changes = 0_u64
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
            @@count_of_scope_changes &+= 1
            @@stopped = false
          end
        end
      end
    end

    # Returns true while a `remember_during` block is open and no script has
    # started in it.
    def self.remembering? : Bool
      @@mutex.synchronize { @@count_of_open_scopes > 0 && !@@stopped }
    end

    # The number of the stretch in which values may be remembered now: inside
    # `remember_during` before any script started. Nil outside one. The
    # number changes when the outermost block ends and when a script starts,
    # so a value kept under one number (see `InstallScopedMemo`) is never
    # read under another.
    def self.current_scope : UInt64?
      @@mutex.synchronize do
        @@count_of_open_scopes > 0 && !@@stopped ? @@count_of_scope_changes : nil
      end
    end

    # Returns the remembered digest of the copy at *install_path*, or computes
    # it with the block and, inside `remember_during` before any script,
    # remembers it.
    def self.digest_of(install_path : String, & : -> String) : String
      key = File.expand_path(install_path)
      remembered, stopped, count_before = @@mutex.synchronize do
        {@@digests_by_path[key]?, @@stopped, @@count_of_forgets}
      end
      return remembered if remembered
      return yield if stopped

      digest = yield
      @@mutex.synchronize do
        if @@count_of_open_scopes > 0 && !@@stopped && @@count_of_forgets == count_before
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

    # Forgets every remembered digest and remembers none for the rest of the
    # open scope, before a dependency's script starts.
    def self.stop_remembering : Nil
      @@mutex.synchronize do
        @@digests_by_path.clear
        @@count_of_forgets &+= 1
        @@count_of_scope_changes &+= 1
        @@stopped = true if @@count_of_open_scopes > 0
      end
    end
  end
end
