require "yaml"
require "./sha256_digest"

module Shards
  # Tracks installed AI documentation files and their checksums.
  #
  # Persisted at `.claude/.ai-docs-info.yml`, this tracker enables
  # conflict detection during updates by storing two checksums per file:
  #
  # - `upstream_checksum`: the checksum of the file as shipped by the shard
  # - `installed_checksum`: the checksum of the file as it exists on disk
  #
  # When both match, the file is unmodified and safe to auto-update.
  # When they differ, the user has customized the file and it should
  # not be overwritten.
  class AIDocsInfo
    CURRENT_VERSION = "1.0"

    # The size and modification time of an installed file when Minecart last
    # wrote or compared it. A later install that finds the same stats on every
    # file of a shard skips reading and hashing them.
    record DestinationStat, size : UInt64, modified_at_unix_seconds : Int64, modified_at_nanosecond : UInt32 do
      # The stats of the file at *path*, or of the file a link there points
      # to (an edit through the link changes those), or nil when nothing is
      # there or the link is dangling.
      def self.of(path : String) : DestinationStat?
        info = File.info?(path)
        return nil unless info

        modified_at = info.modification_time
        new(info.size.to_u64, modified_at.to_unix, modified_at.nanosecond.to_u32)
      end
    end

    # Represents a single tracked file with dual checksums.
    class FileEntry
      property upstream_checksum : String
      property installed_checksum : String
      # Nil when the entry was written by a Minecart that did not record stats,
      # or after `minecart ai-docs reset` restored the file.
      property destination_stat : DestinationStat?

      def initialize(@upstream_checksum, @installed_checksum, @destination_stat : DestinationStat? = nil)
      end

      # Returns `true` if the installed file differs from the upstream version,
      # indicating the user has made local modifications.
      def user_modified?
        upstream_checksum != installed_checksum
      end
    end

    # Tracks all AI doc files installed from a single shard.
    class ShardEntry
      property version : String
      property files : Hash(String, FileEntry)
      # The lock checksum of the shard's source when its docs were installed;
      # nil when it was not known.
      property source_checksum : String?

      def initialize(@version, @files = Hash(String, FileEntry).new, @source_checksum : String? = nil)
      end
    end

    # Map of shard name to its tracked entry.
    getter shards : Hash(String, ShardEntry)

    # Absolute path to the `.ai-docs-info.yml` file.
    getter path : String

    def initialize(@path)
      @shards = Hash(String, ShardEntry).new
      load if File.exists?(@path)
    end

    # Loads tracker state from the YAML file at `#path`.
    def load
      content = File.read(@path)
      pull = YAML::PullParser.new(content)
      pull.read_stream do
        pull.read_document do
          pull.each_in_mapping do
            case pull.read_scalar
            when "version" then pull.read_scalar # skip, already known
            when "shards"
              pull.each_in_mapping do
                shard_name = pull.read_scalar
                version = ""
                source_checksum = nil
                files = Hash(String, FileEntry).new

                pull.each_in_mapping do
                  case pull.read_scalar
                  when "version"         then version = pull.read_scalar
                  when "source_checksum" then source_checksum = pull.read_scalar
                  when "files"
                    pull.each_in_mapping do
                      file_path = pull.read_scalar
                      # Legacy Windows installs sometimes retained the separator
                      # after the project root. Preserve both recorded checksums.
                      if file_path.starts_with?("\\.claude\\") || file_path.starts_with?(".claude\\")
                        file_path = file_path.lstrip('\\').tr("\\", "/")
                      end
                      upstream = ""
                      installed = ""
                      size = nil
                      modified_at_unix_seconds = nil
                      modified_at_nanosecond = nil
                      pull.each_in_mapping do
                        case pull.read_scalar
                        when "upstream_checksum"        then upstream = pull.read_scalar
                        when "installed_checksum"       then installed = pull.read_scalar
                        when "size"                     then size = pull.read_scalar.to_u64?
                        when "modified_at_unix_seconds" then modified_at_unix_seconds = pull.read_scalar.to_i64?
                        when "modified_at_nanosecond"   then modified_at_nanosecond = pull.read_scalar.to_u32?
                        else                                 pull.skip
                        end
                      end
                      destination_stat = read_destination_stat(size, modified_at_unix_seconds, modified_at_nanosecond)
                      files[file_path] = FileEntry.new(upstream, installed, destination_stat)
                    end
                  else pull.skip
                  end
                end

                @shards[shard_name] = ShardEntry.new(version, files, source_checksum)
              end
            else pull.skip
            end
          end
        end
      end
    ensure
      pull.try &.close
    end

    # Persists the current tracker state to the YAML file at `#path`.
    def save
      Dir.mkdir_p(File.dirname(@path))

      File.open(@path, "w") do |file|
        YAML.build(file) do |yaml|
          yaml.mapping do
            yaml.scalar "version"
            yaml.scalar CURRENT_VERSION

            yaml.scalar "shards"
            yaml.mapping do
              @shards.each do |name, entry|
                yaml.scalar name
                yaml.mapping do
                  yaml.scalar "version"
                  yaml.scalar entry.version
                  if source_checksum = entry.source_checksum
                    yaml.scalar "source_checksum"
                    yaml.scalar source_checksum
                  end

                  yaml.scalar "files"
                  yaml.mapping do
                    entry.files.each do |path, file_entry|
                      yaml.scalar path
                      yaml.mapping do
                        yaml.scalar "upstream_checksum"
                        yaml.scalar file_entry.upstream_checksum
                        yaml.scalar "installed_checksum"
                        yaml.scalar file_entry.installed_checksum
                        if destination_stat = file_entry.destination_stat
                          yaml.scalar "size"
                          yaml.scalar destination_stat.size
                          yaml.scalar "modified_at_unix_seconds"
                          yaml.scalar destination_stat.modified_at_unix_seconds
                          yaml.scalar "modified_at_nanosecond"
                          yaml.scalar destination_stat.modified_at_nanosecond
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end

    # A recorded stat needs all three fields, each in range; anything else
    # (an older tracker, a hand edit) records none, so the next install
    # compares the file in full.
    private def read_destination_stat(size : UInt64?, modified_at_unix_seconds : Int64?, modified_at_nanosecond : UInt32?) : DestinationStat?
      return nil unless size && modified_at_unix_seconds && modified_at_nanosecond
      return nil if modified_at_nanosecond > 999_999_999_u32

      DestinationStat.new(size, modified_at_unix_seconds, modified_at_nanosecond)
    end

    # Computes a SHA-256 checksum for the given string content.
    def self.checksum(content : String) : String
      "sha256:#{SHA256Digest.hexdigest(content)}"
    end

    # Computes a SHA-256 checksum for the file at the given path.
    def self.checksum_file(path : String) : String
      checksum(File.read(path))
    end
  end
end
