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
    getter minecart_reason = REASON

    def initialize
    end

    # Each write reports the fresh selection, even after a directory moves.
    def record(volume : String, trees : String, mirrors : String) : Bool
      return false if @minecart_trees[volume]? == trees && @minecart_mirrors == mirrors && @minecart_reason == REASON

      @minecart_trees[volume] = trees
      @minecart_mirrors = mirrors
      @minecart_reason = REASON
      true
    end

    {% unless flag?(:windows) %}
      # Uses the same lock as repo-copy. A missing or unreadable report must
      # never redirect an install or replace another tool's damaged settings.
      def self.publish(volume : String, trees : String, mirrors : String) : Nil
        path = ENV["AGENTC_STORES_FILE"]? || ENV["HOME"]?.try { |home| File.join(home, ".config/agentc/stores.json") }
        return unless path && path.starts_with?("/") && path == File.expand_path(path)

        parent = File.dirname(path)
        Dir.mkdir_p(parent, 0o700)
        directory = File.info(parent, follow_symlinks: false)
        return unless directory.directory? && private_entry?(directory)

        lock = "#{path}.lock"
        if info = File.info?(lock, follow_symlinks: false)
          return unless info.file? && private_entry?(info)
        end
        File.open(lock, "a", 0o600) do |guard|
          guard.flock_exclusive do
            return unless guard.info.same_file?(File.info(lock, follow_symlinks: false))
            locations = read(path)
            return unless locations && locations.record(volume, trees, mirrors)

            content = locations.to_json
            return if content.bytesize >= MAX_BYTES
            replace(path, content)
          end
        end
      rescue File::Error | IO::Error | JSON::ParseException
        # Discovery is advisory. Keep verified installs available to read-only users.
        nil
      end

      private def self.private_entry?(info : File::Info) : Bool
        info.owner_id == LibC.getuid.to_s && (info.permissions.value & 0o022) == 0
      end

      private def self.read(path : String) : StoreLocations?
        if info = File.info?(path, follow_symlinks: false)
          return unless info.file? && private_entry?(info) && info.size <= MAX_BYTES
          from_json(File.read(path))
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
