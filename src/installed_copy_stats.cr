require "json"
require "./checksum"
require "./config"
require "./entry_stat"

module Shards
  # The stats of every entry of each installed copy, kept beside the copies in
  # `lib/.shards.stats` together with the `sha256-v2:` digest the copy had
  # when the stats were taken. A later install that finds every entry of a
  # copy with its recorded stats (and no entry added or removed) reads the
  # digest from here instead of hashing the copy again; any other copy is
  # hashed in full and its record replaced. `Package` decides when a record
  # may vouch for a copy: during an install, before any script started in it,
  # and only while no dependency's postinstall script has ever run in this
  # install directory (a script, or a process it leaves running, could
  # rewrite both a copy and this file).
  #
  # A record is written either right after a full hash, or right after
  # Minecart copies a tree the store has just verified (the copy then holds
  # exactly the store's bytes, with the store's digest). Changing an entry
  # moves its status-change time or inode, which no unprivileged process can
  # set back, so a stale record never matches; a process with local write
  # access could rewrite the record itself, which stays outside the threat
  # model like the cache.
  class InstalledCopyStats
    FORMAT_VERSION = 1_u8
    FILENAME       = INSTALLED_COPY_STATS_FILENAME

    # The digest of one installed copy and the stats of its entries, sorted
    # by path as `Checksum.compute_with_stats` takes them.
    struct CopyRecord
      include JSON::Serializable

      getter digest : String
      getter list_of_entry_stats : Array(EntryStat)

      def initialize(@digest : String, @list_of_entry_stats : Array(EntryStat))
      end
    end

    private struct Document
      include JSON::Serializable

      getter format_version : UInt8
      getter copies_by_name : Hash(String, CopyRecord)

      def initialize(@copies_by_name : Hash(String, CopyRecord), @format_version : UInt8 = FORMAT_VERSION)
      end
    end

    getter path : String

    # The records of the current install directory.
    def self.in_install_path : InstalledCopyStats
      new(File.join(Shards.install_path, FILENAME))
    end

    def initialize(@path : String)
    end

    # The recorded digest of the copy of *name* at *install_path* while every
    # entry still reports its recorded stats; nil when there is no record or
    # the copy changed.
    def digest_if_unchanged(name : String, install_path : String) : String?
      record = read_copies_by_name[name]?
      return nil unless record
      return nil unless Checksum.entries_unchanged?(install_path, record.list_of_entry_stats)

      record.digest
    end

    # Records *digest* for the copy of *name* with *list_of_entry_stats*, or
    # drops its record when the platform keeps no stats.
    def record(name : String, digest : String, list_of_entry_stats : Array(EntryStat)?) : Nil
      copies_by_name = read_copies_by_name
      if list_of_entry_stats
        copies_by_name[name] = CopyRecord.new(digest, list_of_entry_stats)
      else
        return unless copies_by_name.delete(name)
      end
      write(copies_by_name)
    end

    # Drops the record of *name*, once its copy is removed or rewritten.
    def forget(name : String) : Nil
      copies_by_name = read_copies_by_name
      write(copies_by_name) if copies_by_name.delete(name)
    end

    # The records on disk; none when the file is missing, unreadable or of
    # another format, so every copy is hashed in full again.
    private def read_copies_by_name : Hash(String, CopyRecord)
      return {} of String => CopyRecord unless File.file?(path)

      document = Document.from_json(File.read(path))
      return {} of String => CopyRecord unless document.format_version == FORMAT_VERSION
      document.copies_by_name
    rescue JSON::ParseException | JSON::SerializableError | File::Error
      {} of String => CopyRecord
    end

    # Writes the records whole through a rename, so a reader never sees half
    # a file.
    private def write(copies_by_name : Hash(String, CopyRecord)) : Nil
      directory = File.dirname(path)
      return unless Dir.exists?(directory)

      staging = File.tempname(FILENAME, nil, dir: directory)
      begin
        File.write(staging, Document.new(copies_by_name).to_json)
        File.rename(staging, path)
      ensure
        File.delete?(staging)
      end
    end
  end
end
