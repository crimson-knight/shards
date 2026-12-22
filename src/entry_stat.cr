require "json"

module Shards
  # What `lstat` reports about one entry of a source tree (a file or a
  # symlink), kept so a later run can tell whether the entry changed without
  # reading it. A write, a truncate, a `chmod`, a `utime` or a replacement by
  # rename all move the entry's status-change time or its inode number, and
  # neither can be set back by an unprivileged process. So a tree whose
  # entries all report the stats recorded for them still holds the bytes it
  # held when the stats were taken. On a file system with coarse timestamps
  # (HFS+ keeps whole seconds, FAT two seconds) a same-size rewrite in place
  # within the same tick as the recorded stats keeps all of them; that needs
  # local write access, which stays outside the threat model: a process that
  # can write the record can also write the tree.
  #
  # Stats are taken on Unix only; on Windows every caller hashes the tree
  # instead.
  struct EntryStat
    include JSON::Serializable

    # The entry's path relative to the tree root, with `/` separators.
    getter path : String
    getter inode : UInt64
    getter size : UInt64
    # The file type and permission bits (`st_mode`); 16 bits on every Unix.
    getter mode : UInt16
    getter modified_seconds : Int64
    getter modified_nanoseconds : UInt32
    getter changed_seconds : Int64
    getter changed_nanoseconds : UInt32

    def initialize(@path : String, @inode : UInt64, @size : UInt64, @mode : UInt16,
                   @modified_seconds : Int64, @modified_nanoseconds : UInt32,
                   @changed_seconds : Int64, @changed_nanoseconds : UInt32)
    end

    def_equals_and_hash @path, @inode, @size, @mode, @modified_seconds, @modified_nanoseconds, @changed_seconds, @changed_nanoseconds

    # True when *other* has the same inode, size and modification time: the
    # same file, even once a rename moved its status-change time.
    def same_file_as?(other : EntryStat) : Bool
      inode == other.inode && size == other.size &&
        modified_seconds == other.modified_seconds && modified_nanoseconds == other.modified_nanoseconds
    end

    # The bits of `st_mode` this class reads, the same on every Unix.
    FILE_TYPE_MASK = 0o170000_u16
    DIRECTORY_TYPE = 0o040000_u16
    REGULAR_TYPE   = 0o100000_u16
    SYMLINK_TYPE   = 0o120000_u16
    OWNER_EXECUTE  = 0o000100_u16

    # A directory, never a symlink to one.
    def directory? : Bool
      mode & FILE_TYPE_MASK == DIRECTORY_TYPE
    end

    # A regular file, never a symlink to one.
    def regular_file? : Bool
      mode & FILE_TYPE_MASK == REGULAR_TYPE
    end

    # A symlink, whatever it points at.
    def symlink? : Bool
      mode & FILE_TYPE_MASK == SYMLINK_TYPE
    end

    # The owner may execute the entry; this decides its Git-style mode in a digest.
    def owner_execute? : Bool
      mode & OWNER_EXECUTE != 0
    end

    {% unless flag?(:win32) %}
      # The stats of the entry at *full_path*, without following a symlink,
      # or nil when it is missing.
      def self.of(relative_path : String, full_path : String) : EntryStat?
        return nil unless LibC.lstat(full_path.check_no_null_byte, out stat) == 0

        {% if flag?(:darwin) %}
          modified = stat.st_mtimespec
          changed = stat.st_ctimespec
        {% else %}
          modified = stat.st_mtim
          changed = stat.st_ctim
        {% end %}
        new(
          path: relative_path,
          inode: stat.st_ino.to_u64,
          size: stat.st_size.to_u64,
          mode: stat.st_mode.to_u16,
          modified_seconds: modified.tv_sec.to_i64,
          modified_nanoseconds: modified.tv_nsec.to_u32,
          changed_seconds: changed.tv_sec.to_i64,
          changed_nanoseconds: changed.tv_nsec.to_u32,
        )
      end
    {% end %}
  end
end
