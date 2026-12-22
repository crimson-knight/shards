require "json"
require "./checksum"
require "./config"
require "./entry_stat"
require "./install_scoped_memo"

module Shards
  # The stats of every entry of each installed copy, kept beside the copies in
  # `lib/.shards.stats` together with the `sha256-v2:` digest the copy had
  # when the stats were taken. A later install that finds every entry of a
  # copy with its recorded stats (and no entry added or removed) reads the
  # digest from here instead of hashing the copy again; any other copy is
  # hashed in full and its record replaced. `Package` decides when a record
  # may vouch for a copy: during an install, before any script started in it,
  # and only while no dependency script has ever run in this install
  # directory (a script, or a process it leaves running, could rewrite both a
  # copy and this file). The file itself keeps that fact: `Script.run` marks
  # it before any dependency script starts, and nothing clears the mark.
  #
  # A record is written only right after a full hash of the copy, so the
  # first install after the one that wrote a copy hashes it once. Changing an
  # entry moves its status-change time or inode, which no unprivileged process
  # can set back, so a stale record never matches; a process with local write
  # access could rewrite the record itself, which stays outside the threat
  # model like the cache.
  #
  # During an install (see `InstallScopedMemo`) the parsed file is kept with
  # the file's own stats, and with every write this process makes, instead of
  # parsed again by each package's checks. Each read compares the file's
  # stats first: a file another process wrote meanwhile (a second install
  # whose script marked it) is read again, so a mark in place before a read
  # is kept. A mark written while this process is replacing the file can
  # still be overwritten; #62 tracks closing that window. A script start ends
  # the keeping; on Windows, which keeps no stats, every read parses the file.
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
      # Set before any dependency script runs in this install directory and
      # never cleared; only removing the file (or `lib/`) starts afresh.
      @[JSON::Field(key: "a_dependency_script_has_run")]
      getter? a_dependency_script_has_run : Bool = false

      def initialize(@copies_by_name : Hash(String, CopyRecord), @a_dependency_script_has_run : Bool = false,
                     @format_version : UInt8 = FORMAT_VERSION)
      end
    end

    # A parsed document and the stats its file had when this process read or
    # wrote it; nil stats for a missing file.
    private record KeptDocument, document : Document?, file_stat : EntryStat?

    @@kept_documents_by_path = InstallScopedMemo(KeptDocument).new

    getter path : String

    # The records of the current install directory.
    def self.in_install_path : InstalledCopyStats
      new(File.join(Shards.install_path, FILENAME))
    end

    def initialize(@path : String)
    end

    # True once any dependency script has started in this install directory
    # (see `#record_that_a_dependency_script_runs`). An unreadable file reads
    # as true, so a damaged record never lets stats vouch.
    def a_dependency_script_has_run? : Bool
      document = read_document
      document.nil? ? File.exists?(path) : document.a_dependency_script_has_run?
    end

    # Records, before a dependency script starts, that one has run here, and
    # drops every copy record: the script, or a process it leaves running,
    # can change any copy and this file. Stats never vouch here again. Raises
    # when the mark cannot be saved, so no script starts without it.
    def record_that_a_dependency_script_runs : Nil
      write(Document.new({} of String => CopyRecord, a_dependency_script_has_run: true))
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
    # Nothing is recorded once a dependency script has run here. A record only
    # spares a later install a full hash, so one that cannot be saved (a
    # read-only `lib/`, a full disk) is skipped, and the copy is hashed again
    # next time. An older record left in its place vouches only for the entries
    # it lists, as ever.
    def record(name : String, digest : String, list_of_entry_stats : Array(EntryStat)?) : Nil
      return if a_dependency_script_has_run?

      copies_by_name = read_copies_by_name.dup
      if list_of_entry_stats
        copies_by_name[name] = CopyRecord.new(digest, list_of_entry_stats)
      else
        return unless copies_by_name.delete(name)
      end
      write(Document.new(copies_by_name))
    rescue ex : IO::Error
      Log.debug(exception: ex) { "No stats recorded for #{name}" }
    end

    # Drops the record of *name*, once its copy is removed or rewritten.
    def forget(name : String) : Nil
      document = read_document
      return unless document
      copies_by_name = document.copies_by_name.dup
      write(Document.new(copies_by_name, document.a_dependency_script_has_run?)) if copies_by_name.delete(name)
    end

    # The records on disk; none when the file is missing, unreadable or of
    # another format, so every copy is hashed in full again.
    private def read_copies_by_name : Hash(String, CopyRecord)
      document = read_document
      document.nil? ? {} of String => CopyRecord : document.copies_by_name
    end

    # The document on disk, or nil when it is missing, unreadable or of
    # another format.
    private def read_document : Document?
      {% if flag?(:win32) %}
        read_document_from_disk
      {% else %}
        file_stat = EntryStat.of(FILENAME, path)
        kept = @@kept_documents_by_path.fetch(memo_key) { KeptDocument.new(read_document_from_disk, file_stat) }
        return kept.document if kept.file_stat == file_stat

        document = read_document_from_disk
        @@kept_documents_by_path.remember(memo_key, KeptDocument.new(document, file_stat))
        document
      {% end %}
    end

    {% unless flag?(:win32) %}
      # Keeps *document* only while *path* is still the file staged here (the
      # rename may move its status-change time, never its inode, size or
      # modification time): another process may have replaced it already, and
      # its mark must be read.
      private def keep_written_document(document : Document, staged_stat : EntryStat?) : Nil
        file_stat = EntryStat.of(FILENAME, path)
        if file_stat && staged_stat && file_stat.same_file_as?(staged_stat)
          @@kept_documents_by_path.remember(memo_key, KeptDocument.new(document, file_stat))
        else
          @@kept_documents_by_path.forget(memo_key)
        end
      end
    {% end %}

    private def memo_key : String
      File.expand_path(path)
    end

    private def read_document_from_disk : Document?
      return nil unless File.file?(path)

      document = Document.from_json(File.read(path))
      document.format_version == FORMAT_VERSION ? document : nil
    rescue JSON::ParseException | JSON::SerializableError | File::Error
      nil
    end

    # Writes the records whole through a rename, so a reader never sees half
    # a file.
    private def write(document : Document) : Nil
      directory = File.dirname(path)
      unless Dir.exists?(directory)
        @@kept_documents_by_path.forget(memo_key)
        return
      end

      staging = File.tempname(FILENAME, nil, dir: directory)
      begin
        File.write(staging, document.to_json)
        {% if flag?(:win32) %}
          File.rename(staging, path)
        {% else %}
          staged_stat = EntryStat.of(FILENAME, staging)
          File.rename(staging, path)
          keep_written_document(document, staged_stat)
        {% end %}
      rescue ex
        @@kept_documents_by_path.forget(memo_key)
        raise ex
      ensure
        File.delete?(staging)
      end
    end
  end
end
