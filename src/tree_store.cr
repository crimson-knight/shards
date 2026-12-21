require "json"
require "./checksum"
require "./errors"
require "./helpers"
require "./logger"

module Shards
  # One extracted copy of each Git source tree Minecart installs, kept under
  # the cache and named by the tree id. A tree is extracted and hashed once;
  # its record then says "tree id X was verified as digest D" and lists the
  # stats of every entry hashed. A later run that finds every entry with its
  # recorded stats trusts D without reading a byte. When an entry moved, the
  # tree is removed and extracted again.
  #
  # A Git tree id names the exact content of a tree, so the extraction of one
  # tree id is the same source whichever commit or tag pointed at it. The
  # record is as trustworthy as the Git mirror beside it in the cache: a
  # process with local write access can change either, and that stays outside
  # the threat model (see `Package#installed_copy_matches_source?`).
  #
  # Layout under the store root:
  #
  # - `trees/<tree id>/files/` holds the extracted tree,
  # - `trees/<tree id>/record.json` holds its `TreeRecord`,
  # - `locks/<tree id>.lock` serializes writers and keeps readers out while
  #   a tree is replaced,
  # - `staging/` holds extractions in progress, renamed into `trees/` whole.
  #
  # Two Minecart processes may share the store. Readers hold a shared lock on
  # the tree id while they read the tree; extraction and removal hold the
  # exclusive lock (and the process that extracted a tree uses it under that
  # lock), so a reader never sees a tree half written or half gone.
  class TreeStore
    FORMAT_VERSION = 1_u8
    # A SHA-1 (40) or SHA-256 (64) Git object id in lowercase hex.
    TREE_ID_PATTERN = /\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/

    # Raised for a tree id that is not a lowercase SHA-1 or SHA-256 object id.
    class InvalidTreeId < Error
      def initialize(tree_id : String)
        super("Not a Git tree id: #{tree_id.inspect}")
      end
    end

    # Raised when the store cannot be written (a read-only or unwritable
    # cache); callers then check the tree out without storing it.
    class Unavailable < Error
      def initialize(root : String, cause : IO::Error)
        super("The tree store at #{root} cannot be written (#{cause.message})", cause)
      end
    end

    # What the store knows about one extracted tree.
    struct TreeRecord
      include JSON::Serializable

      getter format_version : UInt8
      getter tree_id : String
      # The `sha256-v2:` digest of the extracted files.
      getter digest : String
      # The relative paths the digest covers, sorted.
      getter list_of_entry_paths : Array(String)
      # The stats of those entries when they were hashed; nil on a platform
      # that keeps none, where the tree is hashed again on every use.
      getter list_of_entry_stats : Array(EntryStat)?

      def initialize(@tree_id : String, @digest : String, @list_of_entry_paths : Array(String),
                     @list_of_entry_stats : Array(EntryStat)?, @format_version : UInt8 = FORMAT_VERSION)
      end
    end

    # A tree the store has verified, valid while the block that received it
    # runs.
    record VerifiedTree, files_path : String, record : TreeRecord do
      def digest : String
        record.digest
      end

      def list_of_entry_paths : Array(String)
        record.list_of_entry_paths
      end
    end

    getter root : String

    # The store under the current cache path.
    def self.in_cache : TreeStore
      new(File.join(Shards.cache_path, "minecart-trees"))
    end

    def initialize(@root : String)
    end

    def self.valid_tree_id?(tree_id : String) : Bool
      TREE_ID_PATTERN.matches?(tree_id)
    end

    # Yields the verified tree for *tree_id* while holding a lock on it: the
    # shared lock for a tree already stored, the exclusive lock for one this
    # call stored (or found stored by another process while it waited for
    # that lock). When the store has no tree for the id, or an entry of its tree no
    # longer reports its recorded stats, *extract* first writes the sources
    # into the empty directory it receives, and the store hashes them and
    # records the digest. Raises `InvalidTreeId` before touching the disk for a
    # malformed id; an error from *extract* leaves no tree behind.
    def with_verified_tree(tree_id : String, extract : Proc(String, Nil), & : VerifiedTree -> T) : T forall T
      raise InvalidTreeId.new(tree_id) unless TreeStore.valid_tree_id?(tree_id)

      lock = open_lock(tree_id)
      begin
        if verified = verified_tree(tree_id)
          return yield verified
        end

        # Not stored, or changed: replace it under the exclusive lock and use
        # it while still holding that lock. The shared lock is released first,
        # because two readers that both waited for the exclusive lock while
        # holding the shared one would deadlock.
        lock.flock_unlock
        lock.flock_exclusive
        verified = verified_tree(tree_id) || replace_tree(tree_id, extract)
        yield verified
      ensure
        lock.close
      end
    end

    # Extracts *tree_id* with *extract* into a temporary directory, hashes it
    # and yields it, for a cache the store cannot write. Nothing is kept.
    def self.with_temporary_tree(tree_id : String, extract : Proc(String, Nil), & : VerifiedTree -> T) : T forall T
      raise InvalidTreeId.new(tree_id) unless valid_tree_id?(tree_id)

      directory = File.tempname("minecart-tree-#{tree_id}")
      Dir.mkdir(directory)
      begin
        extract.call(directory)
        tree_digest = Checksum.compute_with_stats(directory)
        yield VerifiedTree.new(directory, TreeRecord.new(tree_id, tree_digest.digest, tree_digest.list_of_entry_paths, tree_digest.list_of_entry_stats))
      ensure
        Helpers.rm_rf(directory)
      end
    end

    # Opens the lock file of *tree_id* and takes its shared lock. A store
    # whose lock cannot be created or taken (an unwritable cache, a file
    # system without locks) is `Unavailable`.
    private def open_lock(tree_id : String) : File
      Dir.mkdir_p(locks_path)
      lock = File.open(lock_path(tree_id), "a")
      begin
        lock.flock_shared
      rescue ex : IO::Error
        lock.close
        raise Unavailable.new(root, ex)
      end
      lock
    rescue ex : File::Error
      raise Unavailable.new(root, ex)
    end

    # The digest the store recorded for *tree_id* when it extracted it, after
    # checking that the tree still matches its record.
    def verified_digest(tree_id : String, extract : Proc(String, Nil)) : String
      with_verified_tree(tree_id, extract, &.digest)
    end

    # The directory holding *tree_id*'s files and record.
    def tree_path(tree_id : String) : String
      File.join(root, "trees", tree_id)
    end

    # The directory holding *tree_id*'s extracted files.
    def files_path(tree_id : String) : String
      File.join(tree_path(tree_id), "files")
    end

    private def record_path(tree_id : String) : String
      File.join(tree_path(tree_id), "record.json")
    end

    private def locks_path : String
      File.join(root, "locks")
    end

    private def lock_path(tree_id : String) : String
      File.join(locks_path, "#{tree_id}.lock")
    end

    private def staging_path : String
      File.join(root, "staging")
    end

    # The tree for *tree_id* when its record is readable, names this tree id
    # and format, and every entry still matches it. Without recorded stats the
    # files are hashed and must give the recorded digest.
    private def verified_tree(tree_id : String) : VerifiedTree?
      record = read_record(tree_id)
      return nil unless record
      return nil unless record.format_version == FORMAT_VERSION && record.tree_id == tree_id

      files = files_path(tree_id)
      return nil unless Dir.exists?(files)

      if list_of_stats = record.list_of_entry_stats
        return nil unless Checksum.entries_unchanged?(files, list_of_stats)
      else
        return nil unless Checksum.compute(files) == record.digest
      end
      VerifiedTree.new(files, record)
    end

    private def read_record(tree_id : String) : TreeRecord?
      path = record_path(tree_id)
      return nil unless File.file?(path)

      TreeRecord.from_json(File.read(path))
    rescue JSON::ParseException | JSON::SerializableError | File::Error
      nil
    end

    # Every staging directory of *tree_id* was left by a process that died
    # while extracting it: a live extraction holds the exclusive lock this
    # caller holds now.
    private def remove_abandoned_staging(tree_id : String) : Nil
      Dir.each_child(staging_path) do |entry|
        Helpers.rm_rf(File.join(staging_path, entry)) if entry.starts_with?(tree_id)
      end
    end

    # Runs under the exclusive lock. Extracts into a staging directory, hashes
    # it, writes its record, and renames it into place whole, so a crash at
    # any point leaves either the old tree, no tree, or the complete new one.
    private def replace_tree(tree_id : String, extract : Proc(String, Nil)) : VerifiedTree
      staging = File.tempname(tree_id, nil, dir: staging_path)
      begin
        begin
          Dir.mkdir_p(staging_path)
          Dir.mkdir_p(File.join(root, "trees"))
          remove_abandoned_staging(tree_id)
          Dir.mkdir(staging)
        rescue ex : File::Error
          raise Unavailable.new(root, ex)
        end
        staged_files = File.join(staging, "files")
        Dir.mkdir(staged_files)
        extract.call(staged_files)

        tree_digest = Checksum.compute_with_stats(staged_files)
        record = TreeRecord.new(tree_id, tree_digest.digest, tree_digest.list_of_entry_paths, tree_digest.list_of_entry_stats)
        File.write(File.join(staging, "record.json"), record.to_json)

        destination = tree_path(tree_id)
        Helpers.rm_rf!(destination) if File.info?(destination, follow_symlinks: false)
        # Renaming the parent leaves each entry's inode and change time alone,
        # so the stats recorded in staging still hold in place.
        File.rename(staging, destination)
        Log.debug { "Stored tree #{tree_id} as #{record.digest}" }
        VerifiedTree.new(files_path(tree_id), record)
      ensure
        Helpers.rm_rf(staging) if File.info?(staging, follow_symlinks: false)
      end
    end
  end
end
