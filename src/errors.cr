module Shards
  class Error < ::Exception
  end

  class Conflict < Error
    getter package

    def initialize(@package : Package)
      super "Error resolving #{package.name} (#{package.requirements.join(", ")})"
    end
  end

  class LockConflict < Error
    def initialize(message)
      super "Outdated #{LOCK_FILENAME} (#{message}). Please run shards update instead."
    end
  end

  # The server moved a branch or tag of a library between two reads, so the
  # versions must be chosen again. `MolinilloSolver#solve` does that by itself.
  class RepositoryChanged < Error
    # The message names the library by *library_name*, as `shard.yml` spells it,
    # and gives *source*, the URL it is fetched from.
    def initialize(library_name : String, source : String)
      super "The repository of #{library_name.inspect} at #{source} changed while Minecart was reading it. Please run the command again."
    end
  end

  # A cache that this run has to change could not be locked, so it was left as
  # it is, and it lacks the wanted commit.
  class CacheLockFailed < Error
    # The message names the library by *library_name*, then gives *reason*: the
    # lock file, and how long the run waited for it or why it cannot be locked.
    def initialize(library_name : String, reason : String)
      super "Could not write the repository cache for #{library_name.inspect}: #{reason}"
    end
  end

  class InvalidLock < Error
    def initialize
      super "Unsupported #{LOCK_FILENAME}. It was likely generated from a newer version of Shards."
    end
  end

  class ParseError < Error
    getter input : String
    getter filename : String
    getter line_number : Int32
    getter column_number : Int32
    property resolver : Resolver?

    def initialize(message, @input, @filename, line_number, column_number)
      @line_number = line_number.to_i
      @column_number = column_number.to_i
      super message
    end

    def to_s(io)
      io << "Error in "
      if resolver = self.resolver
        resolver.name.inspect_unquoted(io)
        io << ':'
      end

      filename = self.filename
      filename = Path[filename].relative_to Dir.current

      io.puts "#{filename}: #{message}"
      io.puts

      lines = input.lines
      from = line_number - 3
      from = 0 if from < 0

      lines[from...line_number].each_with_index do |line, i|
        io.puts "  #{from + i + 1}. #{line}"
      end

      arrow = String.build do |s|
        s << "     "
        (column_number - 1).times { s << ' ' }
        s << '^'
      end
      io.puts arrow.colorize(:green).bold
      io.puts

      io.flush
    end
  end

  class MissingLockChecksum < Error
    def initialize(list_of_unchecksummed_names : Array(String))
      super "#{LOCK_FILENAME} has no checksum for: #{list_of_unchecksummed_names.join(", ")}.\n" \
            "Run `minecart update #{list_of_unchecksummed_names.join(" ")}` to re-resolve these dependencies and record checksums.\n" \
            "Review the change and commit #{LOCK_FILENAME}. " \
            "To install this once without checksums, pass --allow-missing-checksums."
    end
  end

  class InstalledCopyModified < Error
    def initialize(package_name : String, install_path : String)
      super "Checksum verification failed for #{package_name}: the installed copy in #{install_path} no longer matches its locked source.\n" \
            "No dependency scripts were run. Remove #{install_path} and run `minecart install` to reinstall it from the verified source."
    end
  end

  # A postinstall script changed the installed copy of a different package
  # after that copy was verified (for example a nested `shards build` that
  # re-installs another version of a dependency through the shared `lib` link).
  # The install has already removed what the script touched.
  class InstalledCopyChangedByScript < Error
    def initialize(package_name : String, install_path : String, script_owner_name : String, expected : String, actual : String, list_of_removed_paths : Array(String))
      super "Checksum verification failed for #{package_name}: the postinstall script of #{script_owner_name} changed the installed copy in #{install_path} after it was verified against #{LOCK_FILENAME}.\n" \
            "  Expected: #{expected}\n" \
            "  Got:      #{actual}\n" \
            "No further dependency scripts were run. Removed #{list_of_removed_paths.join(", ")} so nothing built from the changed files is reused; " \
            "run `minecart install` again to reinstall from the verified source. " \
            "If it fails the same way, the script of #{script_owner_name} installs dependencies itself: report it to its maintainers."
    end
  end

  # A postinstall script created an entry in the install directory that is
  # outside its own copy and that the lock does not pin (for example a nested
  # install that adds a dependency of its own). The install has already removed it.
  class LibEntryAddedByScript < Error
    def initialize(entry_path : String, script_owner_name : String, list_of_removed_paths : Array(String))
      super "Checksum verification failed: the postinstall script of #{script_owner_name} created #{entry_path}, which #{LOCK_FILENAME} does not pin.\n" \
            "No further dependency scripts were run. Removed #{list_of_removed_paths.join(", ")}; " \
            "run `minecart install` again to reinstall from the verified source. " \
            "If it fails the same way, the script of #{script_owner_name} installs dependencies itself: report it to its maintainers."
    end
  end

  # A path that `Helpers.rm_rf!` tried to remove is still there.
  class PathNotRemoved < Error
    def initialize(path : String)
      super "Could not remove #{path}."
    end
  end

  # Cleanup after a postinstall script could not remove what the script touched.
  # Nothing is reported as removed that is still there.
  class ScriptLeftPathsBehind < Error
    def initialize(script_owner_name : String, list_of_stuck_paths : Array(String), list_of_removed_paths : Array(String))
      super "The postinstall script of #{script_owner_name} left paths that could not be removed: #{list_of_stuck_paths.join(", ")}.\n" \
            "Removed #{list_of_removed_paths.join(", ")}. Remove the remaining paths by hand, then run `minecart install` again."
    end
  end

  # `--frozen` installs only what the lock says, and these entries are in the
  # install directory without being in the lock.
  class UnlockedLibEntry < Error
    def initialize(list_of_entry_paths : Array(String))
      super "#{list_of_entry_paths.join(", ")}: in the install directory, but #{LOCK_FILENAME} does not pin #{list_of_entry_paths.size == 1 ? "it" : "them"}, and `require` can load #{list_of_entry_paths.size == 1 ? "it" : "them"}.\n" \
            "Remove #{list_of_entry_paths.size == 1 ? "it" : "them"}, then run `minecart install --frozen` again."
    end
  end

  class ChecksumMismatch < Error
    def initialize(package_name : String, expected : String, actual : String)
      super "Checksum verification failed for #{package_name}.\n" \
            "  Expected: #{expected}\n" \
            "  Got:      #{actual}\n" \
            "This may indicate the source has been tampered with or force-pushed.\n" \
            "Run `minecart update #{package_name}` to re-resolve the dependency."
    end
  end

  class PinningError < Error
  end
end
