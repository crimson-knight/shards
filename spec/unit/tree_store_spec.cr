require "./spec_helper"
require "../../src/tree_store"
require "../support/count_tree_hashes"
require "../support/test_volume"

private SHA1_TREE_ID   = "a" * 40
private SHA256_TREE_ID = "b" * 64

private class CacheKeyProbe < Shards::GitResolver
  def key_for(tree_id : String, store : Shards::TreeStore) : String
    verified_record_key(tree_id, store)
  end
end

private def store_root : String
  File.join(tmp_path, "tree-store")
end

# An extraction that writes a small fixed tree and counts its calls.
private class CountedExtraction
  getter count_of_calls = 0_u32

  def to_proc : Proc(String, Nil)
    ->(directory : String) do
      @count_of_calls += 1
      Dir.mkdir_p(File.join(directory, "src"))
      File.write(File.join(directory, "shard.yml"), "name: stored\nversion: 1.0.0\n")
      File.write(File.join(directory, "src", "stored.cr"), "module Stored\nend\n")
      nil
    end
  end
end

private def stored_digest(store : Shards::TreeStore, extraction : CountedExtraction, tree_id : String = SHA1_TREE_ID) : String
  store.verified_digest(tree_id, extraction.to_proc)
end

# Runs perl in a child process that takes a lock on *lock_path* (shared
# unless *exclusive*), says "locked", keeps it for *seconds*, then (when
# given) renames *move_from* to *move_to*, writes *marker* and releases the
# lock by exiting. Returns the running process once it holds the lock.
private def hold_lock_in_child(lock_path : String, seconds : Float64, marker : String, *,
                               exclusive : Bool = false, move_from : String = "", move_to : String = "") : Process
  mode = exclusive ? "LOCK_EX" : "LOCK_SH"
  script = %(use Fcntl qw(:flock); my ($lock, $seconds, $marker, $from, $to) = @ARGV; open(my $f, ">>", $lock) or die; flock($f, #{mode}) or die; $| = 1; print "locked\n"; select(undef, undef, undef, $seconds); if ($from ne "") { rename($from, $to) or die "rename: $!"; } open(my $m, ">", $marker) or die; close($m); exit 0;)
  reader, writer = IO.pipe
  process = Process.new("perl", ["-e", script, lock_path, seconds.to_s, marker, move_from, move_to], output: writer)
  writer.close
  reader.gets.should eq("locked")
  process
end

# Whether a child process can take the shared lock on *lock_path* right now,
# without waiting.
private def child_can_share_lock?(lock_path : String) : Bool
  script = %(use Fcntl qw(:flock); open(my $f, ">>", $ARGV[0]) or die; exit(flock($f, LOCK_SH | LOCK_NB) ? 0 : 1);)
  Process.run("perl", ["-e", script, lock_path]).success?
end

module Shards
  describe TreeStore do
    before_each do
      Helpers.rm_rf(store_root)
    end

    {% unless flag?(:windows) %}
      describe ".in_existing_cache" do
        it "never prunes a home tree while a writable mount awaits its first store" do
          Shards.with_test_volume do
            drive = File.join(tmp_path, "drive")
            Dir.mkdir_p(drive)
            prefix = File.realpath(tmp_path) + "/"
            cache = File.join(File.realpath(drive), "shards-cache")
            install = File.join(drive, "missing", "lib")
            Dir.mkdir_p(Shards.cache_path)

            TreeStore.in_existing_cache(install, prefix).should be_nil
            TreeStore.in_existing_cache(install, File.realpath(tmp_path)).should be_nil
            File.exists?(cache).should be_false
            chosen = TreeStore.in_cache(install, prefix)
            chosen.root.should eq(File.join(cache, "minecart-trees"))
            TreeStore.in_cache(install, File.realpath(tmp_path)).root.should eq(chosen.root)
            alternate = File.join(tmp_path, "alternate")
            ENV["SHARDS_CACHE_PATH"] = alternate
            TreeStore.in_cache(install, prefix).root.should eq(File.join(alternate, "minecart-trees"))
            TreeStore.in_existing_cache(install, prefix).try(&.root).should eq(File.join(alternate, "minecart-trees"))
            ENV.delete("SHARDS_CACHE_PATH")
            TreeStore.in_cache(install, prefix).root.should eq(chosen.root)
            (File.info(cache).permissions.value & 0o077).should eq(0)
            TreeStore.in_existing_cache(install, prefix).try(&.root).should eq(chosen.root)

            # A second project reaches this volume through an outside link.
            link = File.join(tmp_path, "alias")
            File.symlink(File.realpath(drive), link)
            TreeStore.in_cache(File.join(link, "lib"), prefix).root.should eq(chosen.root)
            TreeStore.in_cache(install, "").root.should eq(File.join(Shards.cache_path, "minecart-trees"))
            resolver = CacheKeyProbe.new("repo", git_path("repo"))
            resolver.key_for(SHA1_TREE_ID, chosen).should eq(File.join(chosen.root, SHA1_TREE_ID))
          end
        end

        context "at the boundary of a private volume directory" do
          it "accepts an existing owned directory and honors a later programmatic override" do
            Shards.with_test_volume do
              drive = File.join(tmp_path, "disk")
              cache = File.join(drive, "shards-cache")
              Dir.mkdir_p(cache)
              File.chmod(cache, 0o755)
              prefix = File.realpath(tmp_path) + "/"
              expected = File.join(File.realpath(cache), "minecart-trees")
              TreeStore.in_cache(drive, prefix).root.should eq(expected)
              TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(expected)
              Shards.cache_path = File.join(tmp_path, "configured")
              configured = File.join(Shards.cache_path, "minecart-trees")
              TreeStore.in_cache(drive, prefix).root.should eq(configured)
              TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(configured)
            end
          end
        end

        context "just past the boundary of a trusted store" do
          it "falls back on another writer, a read-only directory, a file, or a link" do
            Shards.with_test_volume do
              drive = File.join(tmp_path, "disk")
              cache = File.join(drive, "shards-cache")
              Dir.mkdir_p(cache)
              Dir.mkdir_p(Shards.cache_path)
              prefix = File.realpath(tmp_path) + "/"
              fallback = File.join(Shards.cache_path, "minecart-trees")
              {0o000, 0o200, 0o300, 0o500, 0o600, 0o677, 0o775, 0o757, 0o555}.each do |mode|
                File.chmod(cache, mode)
                TreeStore.in_cache(drive, prefix).root.should eq(fallback)
                TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(fallback)
              end
              File.chmod(cache, 0o700)
              Helpers.rm_rf(cache)
              File.write(cache, "busy")
              TreeStore.in_cache(drive, prefix).root.should eq(fallback)
              TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(fallback)
              File.delete(cache)
              File.symlink(File.realpath(drive), cache)
              TreeStore.in_cache(drive, prefix).root.should eq(fallback)
              TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(fallback)
              File.delete(cache)
              File.symlink(File.join(drive, "missing"), cache)
              TreeStore.in_cache(drive, prefix).root.should eq(fallback)
              TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(fallback)
              File.delete(cache)
              begin
                File.chmod(drive, 0o555)
                TreeStore.in_existing_cache(drive, prefix).try(&.root).should eq(fallback)
                TreeStore.in_cache(drive, prefix).root.should eq(fallback)
                File.exists?(cache).should be_false
              ensure
                File.chmod(drive, 0o700)
              end
            end
          end
        end
      end

      {% if flag?(:darwin) %}
        it "clones two independently writable views from one volume tree" do
          Shards.with_test_volume do
            drive = File.join(tmp_path, "disk")
            Dir.mkdir_p(drive)
            store = TreeStore.in_cache(drive, File.realpath(tmp_path) + "/")
            extraction = CountedExtraction.new
            stored_digest(store, extraction)
            source = store.files_path(SHA1_TREE_ID)
            first = File.join(drive, "first")
            second = File.join(drive, "second")
            Helpers.clone_or_copy_tree(source, first).should be_true
            Helpers.clone_or_copy_tree(source, second).should be_true
            File.write(File.join(first, "shard.yml"), "private")
            File.read(File.join(second, "shard.yml")).should eq(File.read(File.join(source, "shard.yml")))
            File.read(File.join(first, "shard.yml")).should eq("private")
          end
        end
      {% end %}
    {% end %}

    describe ".selection" do
      it "gives each of the 256 input states exactly one permitted action" do
        256_u16.times do |state|
          explicit = state.bit(0) == 1
          mounted = state.bit(1) == 1
          present = state.bit(2) == 1
          writable = state.bit(3) == 1
          trusted = state.bit(4) == 1
          accessible = state.bit(5) == 1
          writer = state.bit(6) == 1
          home = state.bit(7) == 1
          result = TreeStore.selection(explicit, mounted, present, writable, trusted, accessible, writer, home)
          eligible = mounted && !explicit
          reserved = eligible && !present && writable
          usable = eligible && present && accessible && trusted
          fallback = !reserved && !usable
          result.volume?.should eq(usable)
          result.create?.should eq(reserved && writer)
          result.home?.should eq(fallback && (writer || home))
          result.absent?.should eq(!writer && (reserved || (fallback && !home)))
        end
      end

      context "at the boundary of creation" do
        it "reserves an absent writable store without pruning home" do
          TreeStore.selection(false, true, false, true, false, false, false, true).absent?.should be_true
        end
      end

      context "just past the boundary of creation" do
        it "refuses a mount with no write access" do
          TreeStore.selection(false, true, false, false, false, false, true, true).create?.should be_false
        end
      end
    end

    describe ".volume_cache" do
      it "shares the physical install volume across projects" do
        {"/Volumes/A/one/lib", "/Volumes/A/two/lib"}.each do |install|
          TreeStore.volume_cache(install, false).should eq("/Volumes/A/shards-cache")
          TreeStore.volume_cache(install, true).should be_nil
        end
      end

      context "at the boundary of the mount" do
        it "accepts its root" do
          TreeStore.volume_cache("/Volumes/B one", false).should eq("/Volumes/B one/shards-cache")
          TreeStore.volume_cache("/Volumes/B one", false, "/Volumes").should eq("/Volumes/B one/shards-cache")
          TreeStore.volume_cache("/VolumesNext/cache", false, "/Volumes").should be_nil
          TreeStore.volume_cache("/Volumes/A", false, "").should be_nil
        end
      end

      context "just past the boundary of the mount" do
        it "refuses a missing or unrelated volume" do
          {"", "/", "/Volumes", "/Volumes/", "/Volumes//lib", "/Volumes/../lib", "/Volumes/./lib", "/Volumes2/A/lib", "/Users/me/app/lib"}.each do |install|
            TreeStore.volume_cache(install, false).should be_nil
          end
        end
      end
    end

    describe ".trusted_cache?" do
      it "trusts only an owned directory without another writer" do
        {true, false}.each do |directory|
          {true, false}.each do |owned|
            {true, false}.each do |shared|
              TreeStore.trusted_cache?(directory, owned, shared).should eq({directory, owned, shared} == {true, true, false})
            end
          end
        end
      end

      context "at the boundary of exclusive ownership" do
        it "accepts an owned, private directory" do
          TreeStore.trusted_cache?(true, true, false).should be_true
        end
      end

      context "just past the boundary of exclusive ownership" do
        it "refuses another writer" do
          TreeStore.trusted_cache?(true, true, true).should be_false
        end
      end
    end

    describe ".in_cache" do
      it "honors an explicit cache" do
        TreeStore.in_cache.root.should eq(File.join(Shards.cache_path, "minecart-trees"))
      end

      context "at the boundary before the first extraction" do
        it "finds an empty store" do
          TreeStore.in_cache.list_tree_ids.should be_empty
        end
      end

      context "just past the boundary of valid ids" do
        it "refuses an empty id without an extraction" do
          expect_raises(TreeStore::InvalidTreeId, %(Not a Git tree id: "")) { stored_digest(TreeStore.in_cache, CountedExtraction.new, "") }
          File.exists?(TreeStore.in_cache.root).should be_false
        end
      end
    end

    describe ".in_existing_cache" do
      it "reads from the same tree store as installation" do
        store = TreeStore.in_cache
        stored_digest(store, CountedExtraction.new)
        TreeStore.in_existing_cache.try(&.list_tree_ids).should eq([SHA1_TREE_ID])
      end

      context "at the boundary of an empty cache" do
        it "uses the configured cache" do
          Dir.mkdir_p(Shards.cache_path)
          TreeStore.in_existing_cache.try(&.root).should eq(TreeStore.in_cache.root)
        end
      end

      context "just past the boundary after removal" do
        it "does not recreate a missing cache during inspection" do
          Shards.with_test_volume do
            location = File.join(tmp_path, "missing-explicit-cache")
            ENV["SHARDS_CACHE_PATH"] = location
            TreeStore.in_existing_cache.should be_nil
            File.exists?(location).should be_false
          end
        end
      end
    end

    describe "#with_verified_tree" do
      it "verifies before yielding" do
        stored_digest(TreeStore.new(store_root), CountedExtraction.new).empty?.should be_false
      end

      context "at the boundary of a 64 digit tree id" do
        it "accepts the full id" do
          stored_digest(TreeStore.new(store_root), CountedExtraction.new, SHA256_TREE_ID).empty?.should be_false
        end
      end

      context "just past the boundary of a 64 digit tree id" do
        it "refuses another digit" do
          invalid = SHA256_TREE_ID + "0"
          expect_raises(TreeStore::InvalidTreeId, %(Not a Git tree id: "#{invalid}")) { stored_digest(TreeStore.new(store_root), CountedExtraction.new, invalid) }
        end
      end
    end

    describe ".valid_tree_id?" do
      it "accepts lowercase SHA-1 and SHA-256 object ids" do
        TreeStore.valid_tree_id?(SHA1_TREE_ID).should be_true
        TreeStore.valid_tree_id?(SHA256_TREE_ID).should be_true
        TreeStore.valid_tree_id?("0123456789abcdef" * 2 + "01234567").should be_true
      end

      it "refuses ids one character short of or past each length" do
        TreeStore.valid_tree_id?("a" * 39).should be_false
        TreeStore.valid_tree_id?("a" * 41).should be_false
        TreeStore.valid_tree_id?("a" * 63).should be_false
        TreeStore.valid_tree_id?("a" * 65).should be_false
        TreeStore.valid_tree_id?("").should be_false
      end

      it "refuses uppercase hex, other characters and path parts" do
        TreeStore.valid_tree_id?("A" * 40).should be_false
        TreeStore.valid_tree_id?("g" * 40).should be_false
        TreeStore.valid_tree_id?("../" + "a" * 37).should be_false
        TreeStore.valid_tree_id?("a" * 40 + "\n").should be_false
      end
    end

    it "refuses a malformed tree id before writing anything" do
      store = TreeStore.new(store_root)
      extraction = CountedExtraction.new

      expect_raises(TreeStore::InvalidTreeId) { stored_digest(store, extraction, "../" + "a" * 37) }
      extraction.count_of_calls.should eq(0)
      File.exists?(store_root).should be_false
    end

    it "extracts and hashes a tree once, then reads its digest from the record" do
      store = TreeStore.new(store_root)
      extraction = CountedExtraction.new
      Checksum.count_of_tree_hashes = 0_u32

      digest = stored_digest(store, extraction)
      extraction.count_of_calls.should eq(1)
      digest.should eq(Checksum.compute(store.files_path(SHA1_TREE_ID)))
      Checksum.count_of_tree_hashes = 0_u32

      stored_digest(store, extraction).should eq(digest)
      extraction.count_of_calls.should eq(1)
      {% unless flag?(:win32) %}
        # The entries still report their recorded stats, so nothing is hashed.
        Checksum.count_of_tree_hashes.should eq(0)
      {% end %}
    end

    it "yields the stored files, their sorted entry paths and the digest" do
      store = TreeStore.new(store_root)
      extraction = CountedExtraction.new

      store.with_verified_tree(SHA1_TREE_ID, extraction.to_proc) do |tree|
        tree.files_path.should eq(store.files_path(SHA1_TREE_ID))
        tree.list_of_entry_paths.should eq(["shard.yml", File.join("src", "stored.cr")])
        tree.digest.should eq(Checksum.compute(tree.files_path))
      end
    end

    it "keeps one tree per id and accepts a SHA-256 id" do
      store = TreeStore.new(store_root)
      extraction = CountedExtraction.new

      stored_digest(store, extraction, SHA1_TREE_ID)
      stored_digest(store, extraction, SHA256_TREE_ID)
      extraction.count_of_calls.should eq(2)
      Dir.children(File.join(store_root, "trees")).sort.should eq([SHA1_TREE_ID, SHA256_TREE_ID])
    end

    describe "when a stored entry changed after it was recorded" do
      it "extracts again after bytes were appended" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        digest = stored_digest(store, extraction)

        File.open(File.join(store.files_path(SHA1_TREE_ID), "shard.yml"), "a", &.print("license: MIT\n"))

        stored_digest(store, extraction).should eq(digest)
        extraction.count_of_calls.should eq(2)
        File.read(File.join(store.files_path(SHA1_TREE_ID), "shard.yml")).should_not contain("license")
      end

      it "extracts again after a file was added, and after one was removed" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        digest = stored_digest(store, extraction)

        File.write(File.join(store.files_path(SHA1_TREE_ID), "added.cr"), "")
        stored_digest(store, extraction).should eq(digest)
        extraction.count_of_calls.should eq(2)

        File.delete(File.join(store.files_path(SHA1_TREE_ID), "src", "stored.cr"))
        stored_digest(store, extraction).should eq(digest)
        extraction.count_of_calls.should eq(3)
      end

      it "extracts again when same-size bytes were written and the old modification time set back" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        digest = stored_digest(store, extraction)
        path = File.join(store.files_path(SHA1_TREE_ID), "shard.yml")
        modified_at = File.info(path).modification_time

        File.write(path, "name: stolen\nversion: 1.0.0\n")
        File.utime(modified_at, modified_at, path)

        stored_digest(store, extraction).should eq(digest)
        extraction.count_of_calls.should eq(2)
      end

      {% unless flag?(:win32) %}
        it "extracts again after only the mode of a file changed" do
          store = TreeStore.new(store_root)
          extraction = CountedExtraction.new
          digest = stored_digest(store, extraction)

          File.chmod(File.join(store.files_path(SHA1_TREE_ID), "shard.yml"), 0o755)

          stored_digest(store, extraction).should eq(digest)
          extraction.count_of_calls.should eq(2)
        end
      {% end %}
    end

    describe "when the record cannot vouch for the tree" do
      it "extracts again for a record that is not JSON" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        stored_digest(store, extraction)

        File.write(File.join(store.tree_path(SHA1_TREE_ID), "record.json"), "{")

        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(2)
      end

      it "extracts again for a record naming another tree id or format" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        stored_digest(store, extraction)
        record_path = File.join(store.tree_path(SHA1_TREE_ID), "record.json")
        record = TreeStore::TreeRecord.from_json(File.read(record_path))

        other_id = TreeStore::TreeRecord.new(SHA256_TREE_ID, record.digest, record.list_of_entry_paths, record.list_of_entry_stats)
        File.write(record_path, other_id.to_json)
        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(2)

        record = TreeStore::TreeRecord.from_json(File.read(record_path))
        next_format = TreeStore::TreeRecord.new(SHA1_TREE_ID, record.digest, record.list_of_entry_paths, record.list_of_entry_stats, TreeStore::FORMAT_VERSION + 1)
        File.write(record_path, next_format.to_json)
        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(3)
      end

      it "extracts again when the files directory is gone" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        stored_digest(store, extraction)

        Helpers.rm_rf(store.files_path(SHA1_TREE_ID))

        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(2)
        File.exists?(File.join(store.files_path(SHA1_TREE_ID), "shard.yml")).should be_true
      end
    end

    {% unless flag?(:win32) %}
      describe "locking" do
        it "waits for a reader's shared lock to end before replacing a changed tree" do
          store = TreeStore.new(store_root)
          extraction = CountedExtraction.new
          digest = stored_digest(store, extraction)
          File.write(File.join(store.files_path(SHA1_TREE_ID), "added.cr"), "")
          released = File.join(tmp_path, "reader-released")
          File.delete?(released)
          reader = hold_lock_in_child(File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock"), 0.5, released)

          stored_digest(store, extraction).should eq(digest)

          # The replacement waited for the reader: its marker came first.
          File.exists?(released).should be_true
          reader.wait.success?.should be_true
          extraction.count_of_calls.should eq(2)
          File.exists?(File.join(store.files_path(SHA1_TREE_ID), "added.cr")).should be_false
        end

        it "uses a tree another process stored while it waited for the exclusive lock, without extracting" do
          store = TreeStore.new(store_root)
          # The other process's finished tree, ready to be renamed into place.
          other_root = File.join(tmp_path, "tree-store-other")
          Helpers.rm_rf(other_root)
          digest = stored_digest(TreeStore.new(other_root), CountedExtraction.new)
          Dir.mkdir_p(File.join(store_root, "trees"))
          Dir.mkdir_p(File.join(store_root, "locks"))
          released = File.join(tmp_path, "other-released")
          File.delete?(released)
          # It holds the lock while this call finds no tree, and stores its
          # tree before this call can take the exclusive lock.
          other = hold_lock_in_child(File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock"), 0.5, released,
            move_from: TreeStore.new(other_root).tree_path(SHA1_TREE_ID), move_to: store.tree_path(SHA1_TREE_ID))

          extraction = CountedExtraction.new
          stored_digest(store, extraction).should eq(digest)

          File.exists?(released).should be_true
          other.wait.success?.should be_true
          extraction.count_of_calls.should eq(0)
        end

        it "keeps readers out while it extracts, and lets them in once the tree is stored" do
          store = TreeStore.new(store_root)
          lock_path = File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock")
          reader_could_share_during_extraction = true
          extract = ->(directory : String) do
            reader_could_share_during_extraction = child_can_share_lock?(lock_path)
            CountedExtraction.new.to_proc.call(directory)
          end

          store.with_verified_tree(SHA1_TREE_ID, extract) do |tree|
            # The extracting process uses the new tree under its exclusive lock.
            child_can_share_lock?(lock_path).should be_false
            File.exists?(File.join(tree.files_path, "shard.yml")).should be_true
          end

          reader_could_share_during_extraction.should be_false
          child_can_share_lock?(lock_path).should be_true
          store.with_verified_tree(SHA1_TREE_ID, extract) do
            # A verified tree is used under the shared lock, open to readers.
            child_can_share_lock?(lock_path).should be_true
          end
        end

        it "waits for a writer's exclusive lock, then reads the tree it stored" do
          store = TreeStore.new(store_root)
          extraction = CountedExtraction.new
          digest = stored_digest(store, extraction)
          released = File.join(tmp_path, "writer-released")
          File.delete?(released)
          writer = hold_lock_in_child(File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock"), 0.5, released, exclusive: true)

          stored_digest(store, extraction).should eq(digest)

          File.exists?(released).should be_true
          writer.wait.success?.should be_true
          extraction.count_of_calls.should eq(1)
        end

        it "locks the current lock file after the one it waited for was deleted" do
          store = TreeStore.new(store_root)
          lock_path = File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock")
          Dir.mkdir_p(File.dirname(lock_path))
          moved_away = File.join(tmp_path, "deleted-lock")
          File.delete?(moved_away)
          released = File.join(tmp_path, "remover-released")
          File.delete?(released)
          remover = hold_lock_in_child(lock_path, 0.5, released, exclusive: true, move_from: lock_path, move_to: moved_away)

          store.with_verified_tree(SHA1_TREE_ID, CountedExtraction.new.to_proc) do
            # The path names the file this process locked, so others wait for it.
            child_can_share_lock?(lock_path).should be_false
            child_can_share_lock?(moved_away).should be_true
          end

          File.exists?(released).should be_true
          remover.wait.success?.should be_true
        end

        it "removes staging directories a dead process left for the tree it replaces" do
          store = TreeStore.new(store_root)
          Dir.mkdir_p(File.join(store_root, "staging", "#{SHA1_TREE_ID}abandoned", "files"))
          Dir.mkdir_p(File.join(store_root, "staging", "#{SHA256_TREE_ID}other"))

          stored_digest(store, CountedExtraction.new)

          Dir.children(File.join(store_root, "staging")).should eq(["#{SHA256_TREE_ID}other"])
        end
      end
    {% end %}

    describe "record field boundaries" do
      it "reads every integer field at its largest value and refuses one past it" do
        largest = EntryStat.new("a", UInt64::MAX, UInt64::MAX, UInt16::MAX, Int64::MAX, UInt32::MAX, Int64::MIN, UInt32::MAX)
        EntryStat.from_json(largest.to_json).should eq(largest)

        {
          {"inode", UInt64::MAX.to_s},
          {"size", UInt64::MAX.to_s},
          {"mode", UInt16::MAX.to_s},
          {"modified_nanoseconds", UInt32::MAX.to_s},
          {"changed_nanoseconds", UInt32::MAX.to_s},
          {"modified_seconds", Int64::MAX.to_s},
          {"changed_seconds", Int64::MIN.to_s},
        }.each do |field, value|
          one_past = value.starts_with?('-') ? "-#{(value.lchop('-').to_u128 + 1)}" : (value.to_u128 + 1).to_s
          json = largest.to_json.sub(%("#{field}":#{value}), %("#{field}":#{one_past}))
          json.should_not eq(largest.to_json)
          expect_raises(JSON::SerializableError) { EntryStat.from_json(json) }
        end
      end

      it "tells the same file by inode, size and modification time, whatever its status-change time" do
        stat = EntryStat.new("a", 7_u64, 8_u64, 0o100644_u16, 9_i64, 10_u32, 11_i64, 12_u32)

        stat.same_file_as?(EntryStat.new("b", 7_u64, 8_u64, 0o100644_u16, 9_i64, 10_u32, 13_i64, 14_u32)).should be_true
        stat.same_file_as?(EntryStat.new("a", 6_u64, 8_u64, 0o100644_u16, 9_i64, 10_u32, 11_i64, 12_u32)).should be_false
        stat.same_file_as?(EntryStat.new("a", 7_u64, 9_u64, 0o100644_u16, 9_i64, 10_u32, 11_i64, 12_u32)).should be_false
        stat.same_file_as?(EntryStat.new("a", 7_u64, 8_u64, 0o100644_u16, 8_i64, 10_u32, 11_i64, 12_u32)).should be_false
        stat.same_file_as?(EntryStat.new("a", 7_u64, 8_u64, 0o100644_u16, 9_i64, 11_u32, 11_i64, 12_u32)).should be_false
      end

      it "reads every unsigned field at zero and refuses one below it" do
        smallest = EntryStat.new("a", 0_u64, 0_u64, 0_u16, 0_i64, 0_u32, 0_i64, 0_u32)
        EntryStat.from_json(smallest.to_json).should eq(smallest)

        {"inode", "size", "mode", "modified_nanoseconds", "changed_nanoseconds"}.each do |field|
          json = smallest.to_json.sub(%("#{field}":0), %("#{field}":-1))
          json.should_not eq(smallest.to_json)
          expect_raises(JSON::SerializableError) { EntryStat.from_json(json) }
        end
      end

      it "refuses a record whose format version is below zero" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        stored_digest(store, extraction)
        record_path = File.join(store.tree_path(SHA1_TREE_ID), "record.json")

        File.write(record_path, File.read(record_path).sub(%("format_version":#{TreeStore::FORMAT_VERSION}), %("format_version":-1)))

        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(2)
      end

      it "extracts again for a record whose format version is out of range" do
        store = TreeStore.new(store_root)
        extraction = CountedExtraction.new
        stored_digest(store, extraction)
        record_path = File.join(store.tree_path(SHA1_TREE_ID), "record.json")

        File.write(record_path, File.read(record_path).sub(%("format_version":#{TreeStore::FORMAT_VERSION}), %("format_version":256)))

        stored_digest(store, extraction)
        extraction.count_of_calls.should eq(2)
      end
    end

    it "leaves no tree and no staging directory behind when the extraction fails" do
      store = TreeStore.new(store_root)
      failing = ->(directory : String) do
        File.write(File.join(directory, "partial.cr"), "")
        raise Error.new("checkout failed")
      end

      expect_raises(Error, "checkout failed") { store.verified_digest(SHA1_TREE_ID, failing) }
      File.exists?(store.tree_path(SHA1_TREE_ID)).should be_false
      Dir.children(File.join(store_root, "staging")).should be_empty

      extraction = CountedExtraction.new
      stored_digest(store, extraction)
      extraction.count_of_calls.should eq(1)
    end

    {% unless flag?(:win32) %}
      it "raises Unavailable for a store it cannot write, before extracting" do
        Dir.mkdir_p(store_root)
        File.chmod(store_root, 0o555)
        begin
          extraction = CountedExtraction.new
          expect_raises(TreeStore::Unavailable) { stored_digest(TreeStore.new(File.join(store_root, "store")), extraction) }
          extraction.count_of_calls.should eq(0)
        ensure
          File.chmod(store_root, 0o755)
        end
      end

      it "raises Unavailable when the lock opens but the tree cannot be staged" do
        store = TreeStore.new(store_root)
        Dir.mkdir_p(File.join(store_root, "locks"))
        File.touch(File.join(store_root, "locks", "#{SHA1_TREE_ID}.lock"))
        File.chmod(store_root, 0o555)
        begin
          expect_raises(TreeStore::Unavailable) { stored_digest(store, CountedExtraction.new) }
        ensure
          File.chmod(store_root, 0o755)
        end
      end
    {% end %}

    it "extracts and hashes a temporary tree, and removes it afterwards" do
      extraction = CountedExtraction.new
      kept_path = ""

      digest = TreeStore.with_temporary_tree(SHA1_TREE_ID, extraction.to_proc) do |tree|
        kept_path = tree.files_path
        tree.list_of_entry_paths.should eq(["shard.yml", File.join("src", "stored.cr")])
        tree.digest.should eq(Checksum.compute(tree.files_path))
        tree.digest
      end

      digest.should eq(stored_digest(TreeStore.new(store_root), CountedExtraction.new))
      File.exists?(kept_path).should be_false
      expect_raises(TreeStore::InvalidTreeId) { TreeStore.with_temporary_tree("a" * 39, extraction.to_proc) { } }
    end

    it "replaces a tree whose earlier extraction failed half way through removal" do
      store = TreeStore.new(store_root)
      extraction = CountedExtraction.new
      digest = stored_digest(store, extraction)

      # A crash while a changed tree was being removed can leave its record
      # with only some of its files.
      File.delete(File.join(store.files_path(SHA1_TREE_ID), "shard.yml"))

      stored_digest(store, extraction).should eq(digest)
      extraction.count_of_calls.should eq(2)
    end
  end
end
