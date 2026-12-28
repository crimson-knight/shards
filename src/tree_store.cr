require "json"
require "./checksum"
require "./store_locations"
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
  # - `trees/<tree id>/disk_bytes` holds its size, once a removal pass or
  #   `minecart cache` measured it,
  # - `locks/<tree id>.lock` serializes writers and keeps readers out while
  #   a tree is replaced; its modification time is the tree's last use,
  # - `staging/` holds extractions in progress, renamed into `trees/` whole,
  #   and removed trees, renamed out of `trees/` whole before their files go,
  # - `removal.lock` lets one removal pass run at a time; its modification
  #   time is when the last complete one started (see `RemoveUnusedTrees`).
  #
  # Two Minecart processes may share the store. Readers hold a shared lock on
  # the tree id while they read the tree; extraction and removal hold the
  # exclusive lock (and the process that extracted a tree uses it under that
  # lock), so a reader never sees a tree half written or half gone.
  #
  # A lock file is deleted only under its own exclusive lock, and only
  # `LOCK_FILE_GRACE` after its tree went. A process that waited for a deleted
  # lock file holds a lock nobody else can see, so everyone who takes a lock
  # checks that the path still names the locked file, and otherwise starts
  # over. Minecart 2025.11.25.13 shares this layout without that check and
  # without marking uses. The grace covers it: a removal, which can take many
  # seconds, leaves the lock file in place, so only a .13 process that takes
  # the lock of a tree gone for a day in the instant its lock file is deleted
  # could miss a third process that wants the same tree.
  class TreeStore
    FORMAT_VERSION = 1_u8
    # A SHA-1 (40) or SHA-256 (64) Git object id in lowercase hex.
    TREE_ID_PATTERN = /\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/
    # A staging entry starts with its tree id; the date that follows is hex too.
    STAGING_ID_PATTERN = /\A(?:[0-9a-f]{64}|[0-9a-f]{40})/

    TIME_BETWEEN_REMOVAL_PASSES = 1.day
    # How long a lock file outlives its tree.
    LOCK_FILE_GRACE = 1.day
    # Modification times of `removal.lock` that make the next pass due at once.
    TREE_ADDED_MARK   = Time.unix(0)
    PASS_RUNNING_MARK = Time.unix(1)
    # The disk space one entry takes is rounded up to this many bytes, the
    # block size of APFS and of ext4 as usually made.
    DISK_BLOCK_BYTES = 4096_u64
    # The largest size read back from a `disk_bytes` file, 1 PiB. No real tree
    # comes near it, so a larger number is damage and the tree is measured
    # again. Up to 16,383 such sizes add up within a `UInt64`.
    MAX_KEPT_DISK_BYTES = 1_u64 << 50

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

    # A tree in the store and when a Minecart process last used it.
    record StoredTree, tree_id : String, last_used_at : Time

    @@paths_used_in_this_run = Set(String).new
    @@paths_used_mutex = Mutex.new

    getter root : String

    # Selects one tree cache for all installs on a mounted macOS volume.
    # The physical *install* path must be below *prefix*. An *explicit* cache wins.
    def self.volume_cache(install : String, explicit : Bool, prefix : String = "/Volumes/") : String?
      return if explicit || prefix.empty?
      prefix = "#{prefix.rstrip('/')}/"
      return unless install.starts_with?(prefix)

      volume = install.lchop(prefix).split('/', 2)[0]?
      return unless volume
      return if volume.empty? || volume == "." || volume == ".."

      "#{prefix}#{volume}/shards-cache"
    end

    # Requires a real *directory*, *owned* by this account, with *writable_by_others* false.
    def self.trusted_cache?(directory : Bool, owned : Bool, writable_by_others : Bool) : Bool
      directory && owned && !writable_by_others
    end

    # Chooses a store from the facts of one lookup. A missing writable store
    # belongs to this volume even during inspection, before its first writer.
    enum Selection
      Home
      Absent
      Create
      Volume
    end

    # Keeps *explicit* caches and installs outside a *mounted* volume in the
    # user cache. Only a *trusted*, *accessible* directory can be used.
    # An absent entry on a *writable* mount is created only for a *writer*.
    def self.selection(explicit : Bool, mounted : Bool, present : Bool, writable : Bool,
                       trusted : Bool, accessible : Bool, writer : Bool, home : Bool) : Selection
      fallback = writer || home ? Selection::Home : Selection::Absent
      return fallback if explicit || !mounted
      return trusted && accessible ? Selection::Volume : fallback if present
      return fallback unless writable

      writer ? Selection::Create : Selection::Absent
    end

    private def self.selected_cache(install : String, prefix : String, writer : Bool) : String?
      explicit = Shards.explicit_cache_path?
      home = writer ? nil : Shards.existing_cache_path
      candidate = nil
      {% unless flag?(:windows) %}
        unless prefix.empty? || explicit
          path = File.expand_path(install)
          until File.exists?(path)
            parent = File.dirname(path)
            break if parent == path
            path = parent
          end
          candidate = volume_cache(File.realpath(path), explicit, prefix)
        end
      {% end %}

      attempted = false
      loop do
        present = writable = trusted = accessible = false
        {% unless flag?(:windows) %}
          if directory = candidate
            if metadata = File.info?(directory, follow_symlinks: false)
              present = true
              mode = metadata.permissions.value
              trusted = trusted_cache?(metadata.directory?, metadata.owner_id == LibC.getuid.to_s, (mode & 0o022) != 0)
              accessible = trusted && (mode & 0o700) == 0o700 && File::Info.readable?(directory) &&
                           File::Info.writable?(directory) && File::Info.executable?(directory)
            elsif !attempted
              mount = File.dirname(directory)
              writable = (File.info(mount).permissions.value & 0o222) != 0 && File::Info.writable?(mount) && File::Info.executable?(mount)
            end
          end
        {% end %}
        case selection(explicit, !candidate.nil?, present, writable, trusted, accessible, writer, !home.nil?)
        in .home?
          return home unless writer
          cache = Shards.cache_path
        in .absent? then return
        in .volume?
          return candidate unless writer
          cache = candidate || Shards.cache_path
        in .create?
          return unless candidate
          attempted = true
          begin
            Dir.mkdir(candidate, 0o700)
          rescue File::AlreadyExistsError
            # Validate a concurrent writer's directory just like our own.
          end
          next
        end
        {% unless flag?(:windows) %}
          if StoreLocations::Rules.automatic?(writer, explicit)
            volume = candidate.try { |directory| File.dirname(directory) } || "/"
            StoreLocations.publish(volume, File.join(cache, "minecart-trees"), Shards.cache_path)
          end
        {% end %}
        return cache
      end
    rescue File::Error
      writer ? Shards.cache_path : Shards.existing_cache_path
    end

    # Selects the writable store for *install* under the mount *prefix*.
    def self.in_cache(install : String = Shards.install_path, prefix : String = Shards::TREE_VOLUME_PREFIX) : TreeStore
      new(File.join(selected_cache(install, prefix, true) || Shards.cache_path, "minecart-trees"))
    end

    # Looks up the store for *install* under *prefix* without creating it.
    def self.in_existing_cache(install : String = Shards.install_path, prefix : String = Shards::TREE_VOLUME_PREFIX) : TreeStore?
      if cache = selected_cache(install, prefix, false)
        new(File.join(cache, "minecart-trees"))
      end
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

      lock = open_lock(tree_id, exclusive: false)
      begin
        if verified = verified_tree(tree_id)
          mark_used(tree_id, lock)
          return yield verified
        end

        # Not stored, or changed: replace it under the exclusive lock and use
        # it while still holding that lock. The shared lock is released first,
        # because two readers that both waited for the exclusive lock while
        # holding the shared one would deadlock.
        lock.close
        lock = open_lock(tree_id, exclusive: true)
        verified = verified_tree(tree_id) || replace_tree(tree_id, extract)
        mark_used(tree_id, lock)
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

    # Opens the lock file of *tree_id* and takes its shared or exclusive lock.
    # A store whose lock cannot be created or taken (an unwritable cache, a
    # file system without locks, or a lock another process holds when this
    # call does not wait) is `Unavailable`.
    private def open_lock(tree_id : String, *, exclusive : Bool, waits : Bool = true) : File
      Dir.mkdir_p(locks_path)
      loop do
        lock = File.open(lock_path(tree_id), "a")
        begin
          exclusive ? lock.flock_exclusive(blocking: waits) : lock.flock_shared(blocking: waits)
          return lock if still_the_lock_file?(tree_id, lock)
        rescue ex : IO::Error
          lock.close
          raise ex
        end
        lock.close
      end
    rescue ex : IO::Error
      raise Unavailable.new(root, ex)
    end

    # False when the lock file was deleted while this process waited for it.
    private def still_the_lock_file?(tree_id : String, lock : File) : Bool
      current = File.info?(lock_path(tree_id))
      !current.nil? && current.same_file?(lock.info)
    end

    # Yields while holding the lock of *tree_id*, or returns nil at once when
    # another process holds a lock that excludes it, or the store cannot be
    # written.
    private def with_free_lock(tree_id : String, *, exclusive : Bool, & : File -> T) : T? forall T
      lock = begin
        open_lock(tree_id, exclusive: exclusive, waits: false)
      rescue Unavailable
        return
      end
      begin
        yield lock
      ensure
        lock.close
      end
    end

    # Runs under the tree's lock. A mark that cannot be saved (a cache another
    # user owns) only makes the tree look older than it is.
    private def mark_used(tree_id : String, lock : File) : Nil
      @@paths_used_mutex.synchronize { @@paths_used_in_this_run << tree_path(tree_id) }
      lock.touch
    rescue ex : IO::Error
      Log.debug(exception: ex) { "No last use recorded for tree #{tree_id}" }
    end

    # Whether this process used the tree *tree_id*.
    def used_in_this_run?(tree_id : String) : Bool
      @@paths_used_mutex.synchronize { @@paths_used_in_this_run.includes?(tree_path(tree_id)) }
    end

    # The ids of every stored tree, with or without a readable record.
    def list_tree_ids : Array(String)
      list_entries(trees_path).select { |entry| TreeStore.valid_tree_id?(entry) }.sort!
    end

    # Every stored tree, the least recently used first.
    def list_stored_trees : Array(StoredTree)
      list_tree_ids.map { |tree_id| StoredTree.new(tree_id, last_used_at(tree_id)) }
        .sort_by! { |tree| {tree.last_used_at, tree.tree_id} }
    end

    # A tree whose lock file is missing gets one, and its idle time starts now.
    private def last_used_at(tree_id : String) : Time
      path = lock_path(tree_id)
      unless File.info?(path)
        Dir.mkdir_p(locks_path)
        File.touch(path)
      end
      File.info(path).modification_time
    rescue File::Error
      Time.utc
    end

    # The disk space *tree_id* takes: every file, link and directory rounded
    # up to whole blocks. It is measured once and kept beside the record. APFS
    # clones in `lib/` share this space until either side changes.
    def disk_bytes(tree_id : String) : UInt64
      if bytes = read_disk_bytes(tree_id)
        return bytes
      end

      # The lock keeps a writer from replacing the tree while it is measured.
      kept_bytes = with_free_lock(tree_id, exclusive: false) do
        bytes = measure_disk_bytes(tree_path(tree_id))
        begin
          File.write(disk_bytes_path(tree_id), bytes.to_s)
        rescue ex : IO::Error
          Log.debug(exception: ex) { "No size recorded for tree #{tree_id}" }
        end
        bytes
      end
      kept_bytes || measure_disk_bytes(tree_path(tree_id))
    end

    private def read_disk_bytes(tree_id : String) : UInt64?
      bytes = File.read(disk_bytes_path(tree_id)).to_u64?
      bytes if bytes && bytes <= MAX_KEPT_DISK_BYTES
    rescue IO::Error
      nil
    end

    private def measure_disk_bytes(path : String) : UInt64
      info = File.info?(path, follow_symlinks: false)
      return 0_u64 unless info
      return Math.max(1_u64, (info.size.to_u64 + DISK_BLOCK_BYTES - 1) // DISK_BLOCK_BYTES) * DISK_BLOCK_BYTES unless info.directory?

      list_entries(path).sum(DISK_BLOCK_BYTES) { |entry| measure_disk_bytes(File.join(path, entry)) }
    end

    # Removes *tree* unless a process holds its lock or used it after it was
    # listed. Returns true when the tree is gone. The tree leaves `trees/` in
    # one rename, so a crash leaves it whole or leaves a staging directory for
    # the next pass. The lock file stays, touched, for `LOCK_FILE_GRACE`: a
    # process waiting for this lock finds no tree and extracts it again.
    def remove_unless_used(tree : StoredTree) : Bool
      removed = with_free_lock(tree.tree_id, exclusive: true) do |lock|
        next false unless lock.info.modification_time == tree.last_used_at
        next true unless File.info?(tree_path(tree.tree_id), follow_symlinks: false)

        Dir.mkdir_p(staging_path)
        discarded = File.tempname(tree.tree_id, nil, dir: staging_path)
        File.rename(tree_path(tree.tree_id), discarded)
        lock.touch
        Helpers.rm_rf(discarded)
        Log.debug { "Removed tree #{tree.tree_id}, last used #{tree.last_used_at}" }
        true
      end
      removed == true
    rescue ex : IO::Error
      Log.debug(exception: ex) { "Tree #{tree.tree_id} not removed" }
      false
    end

    # Removes what dead processes left in `staging/`. A live extraction or
    # removal holds its tree's exclusive lock, so its directory stays.
    def remove_all_abandoned_staging : Nil
      list_entries(staging_path).compact_map { |entry| entry[STAGING_ID_PATTERN]? }.uniq!.each do |tree_id|
        with_free_lock(tree_id, exclusive: true) { remove_abandoned_staging(tree_id) }
      end
    end

    # Deletes the lock files nobody used for `LOCK_FILE_GRACE` and whose tree
    # is gone.
    def remove_idle_lock_files(now : Time = Time.utc) : Nil
      list_entries(locks_path).each do |entry|
        tree_id = entry.rchop(".lock")
        next unless TreeStore.valid_tree_id?(tree_id) && lock_file_idle?(tree_id, now)

        with_free_lock(tree_id, exclusive: true) do
          File.delete?(lock_path(tree_id)) if lock_file_idle?(tree_id, now)
        rescue ex : File::Error
          Log.debug(exception: ex) { "Lock file of tree #{tree_id} not removed" }
        end
      end
    end

    private def lock_file_idle?(tree_id : String, now : Time) : Bool
      return false if File.info?(tree_path(tree_id), follow_symlinks: false)

      info = File.info?(lock_path(tree_id))
      !info.nil? && now - info.modification_time >= LOCK_FILE_GRACE
    end

    # True when the last complete removal pass started a day ago or more (or in
    # the future, by a clock that was wrong), or when a tree was added or a
    # pass was cut short since.
    def removal_pass_due?(now : Time = Time.utc) : Bool
      info = File.info?(removal_lock_path)
      return true unless info

      time_since_pass = now - info.modification_time
      time_since_pass.negative? || time_since_pass >= TIME_BETWEEN_REMOVAL_PASSES
    end

    # Yields as the only removal pass on this store, or returns at once when
    # another process runs one: two at a time would each make room for the
    # same bytes and remove too much. The pass is recorded once it is
    # complete, unless a tree was added meanwhile.
    def with_removal_pass(& : ->) : Nil
      File.open(removal_lock_path, "a") do |pass|
        begin
          pass.flock_exclusive(blocking: false)
        rescue ex : IO::Error
          Log.debug(exception: ex) { "No removal pass in #{root}" }
          return
        end
        started_at = Time.utc
        pass.touch(PASS_RUNNING_MARK)
        yield
        pass.touch(started_at) if pass.info.modification_time == PASS_RUNNING_MARK
      end
    end

    # Makes the next removal pass due. Without the file it is due already.
    private def request_removal_pass : Nil
      File.touch(removal_lock_path, TREE_ADDED_MARK) if File.info?(removal_lock_path)
    rescue ex : File::Error
      Log.debug(exception: ex) { "No removal pass requested in #{root}" }
    end

    private def list_entries(directory : String) : Array(String)
      Dir.children(directory)
    rescue File::Error
      [] of String
    end

    # The digest the store recorded for *tree_id* when it extracted it, after
    # checking that the tree still matches its record.
    def verified_digest(tree_id : String, extract : Proc(String, Nil)) : String
      with_verified_tree(tree_id, extract, &.digest)
    end

    # The directory holding *tree_id*'s files and record.
    def tree_path(tree_id : String) : String
      File.join(trees_path, tree_id)
    end

    # The directory holding *tree_id*'s extracted files.
    def files_path(tree_id : String) : String
      File.join(tree_path(tree_id), "files")
    end

    private def record_path(tree_id : String) : String
      File.join(tree_path(tree_id), "record.json")
    end

    private def disk_bytes_path(tree_id : String) : String
      File.join(tree_path(tree_id), "disk_bytes")
    end

    private def trees_path : String
      File.join(root, "trees")
    end

    private def removal_lock_path : String
      File.join(root, "removal.lock")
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
      return unless record
      return unless record.format_version == FORMAT_VERSION && record.tree_id == tree_id

      files = files_path(tree_id)
      return unless Dir.exists?(files)

      if list_of_stats = record.list_of_entry_stats
        return unless Checksum.entries_unchanged?(files, list_of_stats)
      else
        return unless Checksum.compute(files) == record.digest
      end
      VerifiedTree.new(files, record)
    end

    private def read_record(tree_id : String) : TreeRecord?
      path = record_path(tree_id)
      return unless File.file?(path)

      TreeRecord.from_json(File.read(path))
    rescue JSON::ParseException | JSON::SerializableError | File::Error
      nil
    end

    # Every staging directory of *tree_id* was left by a process that died
    # while extracting or removing it: a live one holds the exclusive lock
    # this caller holds now.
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
          Dir.mkdir_p(trees_path)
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
        request_removal_pass
        Log.debug { "Stored tree #{tree_id} as #{record.digest}" }
        VerifiedTree.new(files_path(tree_id), record)
      ensure
        Helpers.rm_rf(staging) if File.info?(staging, follow_symlinks: false)
      end
    end
  end
end
