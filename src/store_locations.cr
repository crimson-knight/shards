# crystal: strict
require "json"

module Shards
  # A report of the last default writer on each volume. Cache selection never
  # takes input from this file. Other tools own their own keys in the report.
  class StoreLocations
    include JSON::Serializable
    include JSON::Serializable::Unmapped

    MAX_BYTES = 1_048_576_u32
    REASON    = "Git mirrors can cross volumes. APFS shares writable copies only on the volume holding the verified tree."

    getter minecart_trees = {} of String => String
    getter minecart_mirrors = ""
    getter minecart_reason = ""
    protected setter minecart_trees : Hash(String, String)
    protected setter minecart_mirrors : String
    protected setter minecart_reason : String

    def initialize
    end

    # Reads the report from *pull*. The default Serializable reader treats
    # explicit null as a missing key when the field has a default. Only an
    # absent key may take a default here.
    {% if @top_level.has_constant?(:Override) %}
      @[Override]
    {% end %}
    def self.new(pull : JSON::PullParser) : self
      report = new
      attribute = nil
      pull.read_object do |key|
        attribute = key
        case key
        when "minecart_trees"   then report.minecart_trees = Hash(String, String).new(pull)
        when "minecart_mirrors" then report.minecart_mirrors = pull.read_string
        when "minecart_reason"  then report.minecart_reason = pull.read_string
        else                         report.json_unmapped[key] = JSON::Any.new(pull)
        end
        attribute = nil
      end
      report
    rescue error : JSON::ParseException
      raise JSON::SerializableError.new(error.message, name, attribute, *error.location, error)
    end

    # Returns true if recording *trees* for *volume*, the current *mirrors*
    # or the placement reason changes the report.
    def record(volume : String, trees : String, mirrors : String) : Bool
      return false if Rules.current?(@minecart_trees[volume]? == trees, @minecart_mirrors == mirrors, @minecart_reason == REASON)

      @minecart_trees[volume] = trees
      @minecart_mirrors = mirrors
      @minecart_reason = REASON
      true
    end

    # Publication depends only on the current writer, location and file
    # observations. The installer always chooses the source independently.
    module Rules
      # A *writer* reports only a default selection, with no *explicit* cache.
      def self.automatic?(writer : Bool, explicit : Bool) : Bool
        writer && !explicit
      end

      # An identical *tree*, *mirrors* and *reason* keep the report intact.
      def self.current?(tree : Bool, mirrors : Bool, reason : Bool) : Bool
        tree && mirrors && reason
      end

      # A file of the expected *kind* must be *owned* by this account and
      # exclude *shared_write* access for group and other users.
      def self.trusted?(kind : Bool, owned : Bool, shared_write : Bool) : Bool
        kind && owned && !shared_write
      end

      # The smallest report is {}. Compare *bytes* before allocating input.
      def self.readable?(bytes : UInt64) : Bool
        2_u64 <= bytes <= MAX_BYTES
      end

      # The serialized *bytes* must leave room for the final newline.
      def self.fits?(bytes : UInt32) : Bool
        bytes < MAX_BYTES
      end
    end

    {% unless flag?(:windows) %}
      # Returns the absolute report path from *setting* or *home*. An invalid
      # explicit path disables publication for this invocation.
      def self.destination(setting : String?, home : String?) : String?
        path = setting || home.try { |root| File.join(root, ".config/agentc/stores.json") unless root.empty? }
        return unless path && path.starts_with?('/') && !path.ends_with?('/') && !path.includes?('\0')
        path if path == File.expand_path(path)
      end

      # Reports the selected *trees* on *volume* and the path to *mirrors*
      # using the account and settings in *environment*.
      # AGENTC_STORES_FILE overrides HOME/.config/agentc/stores.json. An
      # unusable report leaves the install and previous contents intact.
      def self.publish(volume : String, trees : String, mirrors : String, environment : ENV.class = ENV) : Nil
        path = destination(environment["AGENTC_STORES_FILE"]?, environment["HOME"]?)
        return unless path

        parent = File.dirname(path)
        Dir.mkdir_p(parent, 0o700)
        directory = File.info(parent, follow_symlinks: false)
        return unless trusted_entry?(directory, directory.directory?)

        lock = "#{path}.lock"
        if info = File.info?(lock, follow_symlinks: false)
          return unless trusted_entry?(info, info.file?)
        end
        File.open(lock, "a", 0o600) do |guard|
          with_current_lock(guard, lock) do
            locations = read(path)
            return unless locations && locations.record(volume, trees, mirrors)

            content = locations.to_json
            return unless Rules.fits?(content.bytesize.to_u32)
            replace(path, content)
          end
        end
      rescue File::Error | IO::Error | JSON::ParseException
        # Discovery is advisory. Keep verified installs available to read-only users.
        nil
      end

      # Yields while *guard* exclusively owns the file still named by *lock*.
      # Removal, replacement or a permission change invalidates this write.
      def self.with_current_lock(guard : File, lock : String, & : -> Nil) : Nil
        guard.flock_exclusive do
          named = File.info?(lock, follow_symlinks: false)
          return unless named && guard.info.same_file?(named) && trusted_entry?(named, named.file?)
          yield
        end
      end

      private def self.trusted_entry?(entry : File::Info, kind : Bool) : Bool
        Rules.trusted?(kind, entry.owner_id == LibC.getuid.to_s, (entry.permissions.value & 0o022) != 0)
      end

      private def self.read(path : String) : StoreLocations?
        if info = File.info?(path, follow_symlinks: false)
          return unless trusted_entry?(info, info.file?) && Rules.readable?(info.size.to_u64)
          File.open(path) do |file|
            return unless file.info.same_file?(info)
            text = file.read_string(info.size.to_i32)
            return unless file.read_byte.nil? && text.valid_encoding?
            from_json(text)
          end
        else
          new
        end
      end

      private def self.replace(path : String, content : String) : Nil
        file = File.tempfile("minecart-", ".json", dir: File.dirname(path))
        begin
          file.chmod(0o600)
          file.puts(content)
          file.close
          File.rename(file.path, path)
        ensure
          file.close
          File.delete?(file.path)
        end
      end
    {% end %}
  end
end
