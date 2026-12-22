require "./sha256_digest"
require "./config"
require "./entry_stat"

module Shards
  # Directory digests recorded as `shard.lock` checksums.
  #
  # `sha256-v2:` (written now) hashes a shard's source tree entry by entry:
  # each entry's Git-style mode (regular file, executable file, or symlink), its
  # path, and its bytes. A symlink's bytes are its link text; links are never
  # followed, the way Git records them, so a link to an absolute path or outside
  # the shard is pinned by where it points, not by what it points at. A real
  # top-level `lib/` directory, and a top-level `lib` link to any other target,
  # is hashed like any other entry. Left out are VCS metadata and a top-level
  # `lib` link to INSTALLED_LIB_LINK_TARGET: the link `Package#install` writes
  # into every installed copy that has no `lib` of its own. A source that ships
  # that exact link installs to the same files as one that does not, so the
  # two hash alike; installed copies and fresh checkouts then compare equal.
  #
  # `sha256:` (legacy v1) is the digest Minecart 2025.11.25.8 and earlier wrote.
  # It skipped a top-level `lib/` and symlinked directories, and followed live
  # file links. Existing entries are still verified with exactly those rules so
  # current lock files keep installing; `minecart lock --update-checksums` and
  # `minecart update` verify them and record `sha256-v2:` instead.
  module Checksum
    PREFIX               = "sha256-v2:"
    LEGACY_SHA256_PREFIX = "sha256:"
    EXCLUDED_DIRS        = {".git", ".hg", ".fossil", ".fslckout", "_FOSSIL_"}
    # Target of the `lib` link `Package#install` writes from a shard to the
    # project install path (one `..` per part of INSTALL_DIR).
    INSTALLED_LIB_LINK_TARGET = File.join(Path.new(INSTALL_DIR).parts.map { ".." })

    private REGULAR_FILE_MODE    = "100644"
    private EXECUTABLE_FILE_MODE = "100755"
    private SYMLINK_MODE         = "120000"

    # The current (`sha256-v2:`) digest of the source tree at *path*.
    def self.compute(path : String) : String
      digest_entries(sorted_entries(path))
    end

    # A tree's `sha256-v2:` digest, the relative paths it hashed (sorted),
    # and the stats of those entries taken before any of them was read (nil
    # where the platform keeps no stats).
    record TreeDigest,
      digest : String,
      list_of_entry_paths : Array(String),
      list_of_entry_stats : Array(EntryStat)?

    # The `sha256-v2:` digest of the tree at *path* with its entry paths and
    # their stats. Each stat is taken before the entry is read, so an entry
    # written while it is hashed no longer matches its recorded stat.
    def self.compute_with_stats(path : String) : TreeDigest
      list_of_entries = sorted_entries(path)
      TreeDigest.new(digest_entries(list_of_entries), list_of_entries.map(&.relative_path), stats_of(list_of_entries))
    end

    # The stats of the entries `compute` hashes under *path*, sorted by path,
    # without reading any of them; nil where the platform keeps no stats.
    def self.entry_stats(path : String) : Array(EntryStat)?
      stats_of(sorted_entries(path))
    end

    # True when the tree at *path* holds exactly the entries of
    # *list_of_stats* (sorted by path, as `compute_with_stats` records them),
    # and each still reports its recorded stats. Entries `compute` skips are
    # skipped here too. Always false on a platform that keeps no stats.
    def self.entries_unchanged?(path : String, list_of_stats : Array(EntryStat)) : Bool
      {% if flag?(:win32) %}
        false
      {% else %}
        list_of_entries = sorted_entries(path)
        return false unless list_of_entries.size == list_of_stats.size

        list_of_entries.each_with_index do |entry, index|
          return false unless entry.stat == list_of_stats[index]
        end
        true
      {% end %}
    end

    # The relative paths `compute` hashes under *path*.
    def self.entry_paths(path : String) : Array(String)
      collect_entries(path).map(&.relative_path)
    end

    # The `sha256-v2:` digest of just *list_of_relative_paths* under *path*,
    # or nil when one of them is missing. Comparing it with the digest of a
    # fresh checkout tells whether every source file is unchanged in an
    # installed copy that also holds postinstall output.
    def self.compute_entries(path : String, list_of_relative_paths : Array(String)) : String?
      list_of_entries = list_of_relative_paths.sort.map do |relative_path|
        entry = TreeEntry.at(relative_path, File.join(path, relative_path))
        return nil unless entry && (entry.symlink? || entry.regular_file?)
        entry
      end
      digest_entries(list_of_entries)
    end

    # The legacy (`sha256:`) digest, computed with its original rules, so a
    # lock entry written by an earlier Minecart can still be verified.
    def self.compute_legacy_sha256(path : String) : String
      legacy_digest(path, collect_legacy_files(path))
    end

    # One entry of a tree with what a single `lstat` said about it when the
    # tree was walked. Everything Minecart asks about the entry later (its
    # kind, its mode, its recorded stats) is read from there.
    private struct TreeEntry
      getter relative_path : String
      getter full_path : String

      {% if flag?(:win32) %}
        def initialize(@relative_path : String, @full_path : String, @info : File::Info)
        end

        # The entry at *full_path*, or nil when it is missing.
        def self.at(relative_path : String, full_path : String) : TreeEntry?
          info = File.info?(full_path, follow_symlinks: false)
          info ? new(relative_path, full_path, info) : nil
        end

        delegate symlink?, directory?, to: @info

        def regular_file? : Bool
          @info.file?
        end

        def owner_execute? : Bool
          @info.permissions.owner_execute?
        end
      {% else %}
        getter stat : EntryStat

        def initialize(@relative_path : String, @full_path : String, @stat : EntryStat)
        end

        # The entry at *full_path*, or nil when it is missing. Any other
        # failure (a directory that cannot be searched) raises, so an entry
        # that cannot be read is never left out of a digest.
        def self.at(relative_path : String, full_path : String) : TreeEntry?
          stat = EntryStat.of(relative_path, full_path)
          if stat.nil? && File.info?(full_path, follow_symlinks: false)
            stat = EntryStat.of(relative_path, full_path)
          end
          stat ? new(relative_path, full_path, stat) : nil
        end

        delegate symlink?, directory?, regular_file?, owner_execute?, to: @stat
      {% end %}
    end

    private def self.stats_of(list_of_entries : Array(TreeEntry)) : Array(EntryStat)?
      {% if flag?(:win32) %}
        nil
      {% else %}
        list_of_entries.map(&.stat)
      {% end %}
    end

    private def self.sorted_entries(path : String) : Array(TreeEntry)
      collect_entries(path).sort_by!(&.relative_path)
    end

    # The digest of *list_of_entries*, sorted by relative path.
    private def self.digest_entries(list_of_entries : Array(TreeEntry)) : String
      digest = SHA256Digest.new
      list_of_entries.each do |entry|
        if entry.symlink?
          entry_mode = SYMLINK_MODE
          content = File.readlink(entry.full_path)
        else
          entry_mode = entry.owner_execute? ? EXECUTABLE_FILE_MODE : REGULAR_FILE_MODE
          content = File.read(entry.full_path)
        end
        # Hash: mode + NUL + relative_path + NUL + byte size + NUL + content
        digest.update(entry_mode)
        digest.update("\0")
        digest.update(entry.relative_path)
        digest.update("\0")
        digest.update(content.bytesize.to_s)
        digest.update("\0")
        digest.update(content)
      end

      "#{PREFIX}#{digest.final.hexstring}"
    end

    private def self.legacy_digest(path : String, list_of_files : Array(String)) : String
      digest = SHA256Digest.new
      list_of_files.sort.each do |relative_path|
        content = legacy_file_content(File.join(path, relative_path))
        digest.update(relative_path)
        digest.update("\0")
        digest.update(content.bytesize.to_s)
        digest.update("\0")
        digest.update(content)
      end

      "#{LEGACY_SHA256_PREFIX}#{digest.final.hexstring}"
    end

    # Computes the digest of *path* with the algorithm that produced *expected*.
    def self.compute_like(expected : String, path : String) : String
      legacy_sha256?(expected) ? compute_legacy_sha256(path) : compute(path)
    end

    def self.verify(path : String, expected : String) : Bool
      compute_like(expected, path) == expected
    end

    def self.current?(checksum : String) : Bool
      checksum.starts_with?(PREFIX)
    end

    def self.legacy_sha256?(checksum : String) : Bool
      checksum.starts_with?(LEGACY_SHA256_PREFIX)
    end

    # True for an entry an earlier Minecart wrote (`git-tree:` or v1 `sha256:`).
    def self.legacy?(checksum : String) : Bool
      legacy_sha256?(checksum) || checksum.starts_with?(LEGACY_GIT_TREE_PREFIX)
    end

    # Every file and symlink under *base_path*, each read with one `lstat`.
    # Symlinked directories are entries, never descended into.
    private def self.collect_entries(base_path : String, prefix : String = "") : Array(TreeEntry)
      list_of_entries = [] of TreeEntry

      Dir.each_child(base_path) do |name|
        relative = prefix.empty? ? name : File.join(prefix, name)
        entry = TreeEntry.at(relative, File.join(base_path, name))
        next unless entry

        if entry.symlink?
          next if prefix.empty? && name == INSTALL_DIR && File.readlink(entry.full_path) == INSTALLED_LIB_LINK_TARGET
          list_of_entries << entry
        elsif entry.directory?
          next if prefix.empty? && EXCLUDED_DIRS.includes?(name)
          list_of_entries.concat(collect_entries(entry.full_path, relative))
        elsif entry.regular_file?
          list_of_entries << entry
        end
      end

      list_of_entries
    end

    # Legacy v1 rule: a broken symlink is hashed by its link text; a live one
    # by its target's content.
    private def self.legacy_file_content(full_path : String) : String
      if File.symlink?(full_path) && !File.exists?(full_path)
        "symlink:#{File.readlink(full_path)}"
      else
        File.read(full_path)
      end
    end

    # Legacy v1 rule: symlinked directories and a top-level `lib` directory are
    # skipped entirely.
    private def self.collect_legacy_files(base_path : String, prefix : String = "") : Array(String)
      files = [] of String

      Dir.each_child(base_path) do |entry|
        relative = prefix.empty? ? entry : File.join(prefix, entry)
        full = File.join(base_path, entry)

        if File.directory?(full)
          next if File.symlink?(full)
          next if EXCLUDED_DIRS.includes?(entry)
          next if entry == INSTALL_DIR && prefix.empty?
          files.concat(collect_legacy_files(full, relative))
        elsif File.file?(full) || File.symlink?(full)
          files << relative
        end
      end

      files
    end
  end
end
