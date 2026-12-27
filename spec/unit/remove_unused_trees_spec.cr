require "./spec_helper"
require "../../src/remove_unused_trees"
require "../support/forget_trees_used_in_this_run"

private OLDEST_ID = "a" * 40
private MIDDLE_ID = "b" * 64
private NEWEST_ID = "c" * 40
private NO_LIMIT  = UInt64::MAX

private def store_root : String
  File.join(tmp_path, "limited-store")
end

private def lock_path(tree_id : String) : String
  File.join(store_root, "locks", "#{tree_id}.lock")
end

private def removal_lock_path : String
  File.join(store_root, "removal.lock")
end

private def staging_path : String
  File.join(store_root, "staging")
end

# Stores a tree of one file with *content*, last used *idle* ago.
private def store_tree(store : Shards::TreeStore, tree_id : String, idle : Time::Span, content : String = "") : Nil
  extract = ->(directory : String) { File.write(File.join(directory, "shard.yml"), content) }
  store.verified_digest(tree_id, extract)
  File.touch(lock_path(tree_id), Time.utc - idle)
end

# Three trees last used 3, 2 and 1 days ago, stored by an earlier run.
private def store_three_trees : Shards::TreeStore
  store = Shards::TreeStore.new(store_root)
  store_tree(store, OLDEST_ID, 3.days)
  store_tree(store, MIDDLE_ID, 2.days)
  store_tree(store, NEWEST_ID, 1.day)
  Shards::TreeStore.forget_trees_used_in_this_run
  store
end

private def total_bytes(store : Shards::TreeStore) : UInt64
  store.list_tree_ids.sum(0_u64) { |tree_id| store.disk_bytes(tree_id) }
end

private def remove_unused(store : Shards::TreeStore, max_days : UInt16 = UInt16::MAX, max_bytes : UInt64 = NO_LIMIT) : Nil
  Shards::RemoveUnusedTrees.new(store, max_days, max_bytes).perform
end

# Runs the block while another process holds a lock on *path*.
private def while_another_process_locks(path : String, mode : String, & : ->) : Nil
  script = %(use Fcntl qw(:flock); $| = 1; open(my $f, ">>", $ARGV[0]) or die; flock($f, #{mode}) or die; print "locked\n"; <STDIN>; exit 0;)
  Process.run("perl", ["-e", script, path], input: :pipe, output: :pipe) do |process|
    process.output.gets.should eq("locked")
    yield
    process.input.puts
  end
end

module Shards
  describe RemoveUnusedTrees do
    before_each do
      Helpers.rm_rf(store_root)
      TreeStore.forget_trees_used_in_this_run
    end

    describe "the limit on days without use" do
      it "removes a tree at the limit and keeps one a minute inside it" do
        store = TreeStore.new(store_root)
        store_tree(store, OLDEST_ID, 30.days)
        store_tree(store, NEWEST_ID, 30.days - 1.minute)
        TreeStore.forget_trees_used_in_this_run

        remove_unused(store, max_days: 30_u16)

        store.list_tree_ids.should eq([NEWEST_ID])
        Dir.children(staging_path).should be_empty
      end

      it "removes a tree used a moment ago at zero days, and one marked in the future" do
        store = TreeStore.new(store_root)
        store_tree(store, OLDEST_ID, 0.seconds)
        store_tree(store, NEWEST_ID, -1.day)
        TreeStore.forget_trees_used_in_this_run

        remove_unused(store, max_days: 0_u16)

        store.list_tree_ids.should be_empty
      end

      it "keeps every tree at the largest limit" do
        store = store_three_trees
        remove_unused(store, max_days: UInt16::MAX)
        store.list_tree_ids.size.should eq(3)
      end
    end

    describe "the limit on size" do
      it "keeps every tree while the store takes exactly the limit" do
        store = store_three_trees
        remove_unused(store, max_bytes: total_bytes(store))
        store.list_tree_ids.should eq([OLDEST_ID, MIDDLE_ID, NEWEST_ID])
      end

      it "removes only the least recently used tree one byte past the limit" do
        store = store_three_trees
        remove_unused(store, max_bytes: total_bytes(store) - 1)
        store.list_tree_ids.should eq([MIDDLE_ID, NEWEST_ID])
      end

      it "removes trees in order of last use until the store fits" do
        store = store_three_trees
        remove_unused(store, max_bytes: store.disk_bytes(NEWEST_ID))
        store.list_tree_ids.should eq([NEWEST_ID])
      end

      it "removes every tree at zero" do
        store = store_three_trees
        remove_unused(store, max_bytes: 0_u64)
        store.list_tree_ids.should be_empty
      end
    end

    it "never removes a tree this run used, and counts it toward the size" do
      store = store_three_trees
      store.verified_digest(OLDEST_ID, ->(_directory : String) { raise "extracted a stored tree" })
      File.touch(lock_path(OLDEST_ID), Time.utc - 99.days)

      remove_unused(store, max_bytes: store.disk_bytes(OLDEST_ID))
      store.list_tree_ids.should eq([OLDEST_ID])

      remove_unused(store, max_days: 0_u16, max_bytes: 0_u64)
      store.list_tree_ids.should eq([OLDEST_ID])
    end

    it "removes a tree whose record is unreadable by the same limits" do
      store = store_three_trees
      {OLDEST_ID, NEWEST_ID}.each { |tree_id| File.write(File.join(store.tree_path(tree_id), "record.json"), "{") }

      remove_unused(store, max_days: 3_u16)

      store.list_tree_ids.should eq([MIDDLE_ID, NEWEST_ID])
    end

    it "finishes a pass when a kept size is damaged, and measures that tree again" do
      store = store_three_trees
      limit = total_bytes(store)
      File.write(File.join(store.tree_path(OLDEST_ID), "disk_bytes"), UInt64::MAX.to_s)

      # The tree now holds its size file too, one more block.
      remove_unused(store, max_bytes: limit + Shards::TreeStore::DISK_BLOCK_BYTES)

      store.list_tree_ids.should eq([OLDEST_ID, MIDDLE_ID, NEWEST_ID])
      total_bytes(store).should be_close(limit, Shards::TreeStore::DISK_BLOCK_BYTES)
      store.removal_pass_due?.should be_false
    end

    it "removes the links in a tree and leaves what they point to" do
      outside = File.join(tmp_path, "outside-the-store")
      Helpers.rm_rf(outside)
      Dir.mkdir_p(outside)
      outside_file = File.join(outside, "kept.txt")
      File.write(outside_file, "kept")
      store = TreeStore.new(store_root)
      extract = ->(directory : String) do
        File.symlink(outside, File.join(directory, "linked_directory"))
        File.symlink(outside_file, File.join(directory, "linked_file"))
      end
      store.verified_digest(OLDEST_ID, extract)
      TreeStore.forget_trees_used_in_this_run

      remove_unused(store, max_days: 0_u16)

      store.list_tree_ids.should be_empty
      Dir.children(staging_path).should be_empty
      Dir.children(outside).should eq(["kept.txt"])
      File.read(outside_file).should eq("kept")
    end

    {% unless flag?(:win32) %}
      it "skips a tree another process reads, then removes it once that process is done" do
        store = store_three_trees
        while_another_process_locks(lock_path(OLDEST_ID), "LOCK_SH") do
          remove_unused(store, max_days: 0_u16)
          store.list_tree_ids.should eq([OLDEST_ID])
          File.exists?(File.join(store.files_path(OLDEST_ID), "shard.yml")).should be_true
        end

        remove_unused(store, max_days: 0_u16)
        store.list_tree_ids.should be_empty
      end

      it "leaves the staging directory and lock of a tree another process extracts" do
        store = store_three_trees
        extracted_id = "d" * 40
        staging = File.tempname(extracted_id, nil, dir: staging_path)
        Dir.mkdir_p(File.join(staging, "files"))
        while_another_process_locks(lock_path(extracted_id), "LOCK_EX") do
          File.touch(lock_path(extracted_id), Time.utc - 2.days)
          remove_unused(store, max_days: 0_u16)
          Dir.exists?(File.join(staging, "files")).should be_true
          File.exists?(lock_path(extracted_id)).should be_true
        end

        # Without that process the directory is abandoned, and the lock is idle.
        remove_unused(store, max_days: 0_u16)
        Dir.children(staging_path).should be_empty
        File.exists?(lock_path(extracted_id)).should be_false
      end

      it "removes nothing while another process runs a pass, and leaves the next pass due" do
        store = store_three_trees
        File.touch(removal_lock_path, Time.utc - 2.days)
        while_another_process_locks(removal_lock_path, "LOCK_EX") do
          remove_unused(store, max_days: 1_u16)
          store.list_tree_ids.size.should eq(3)
        end

        remove_unused(store, max_days: 1_u16)
        store.list_tree_ids.should be_empty
      end

      it "leaves a store it cannot write alone, without raising" do
        store = store_three_trees
        list_of_directories = {store_root, File.join(store_root, "trees"), File.join(store_root, "locks"), staging_path}
        list_of_directories.each { |directory| File.chmod(directory, 0o555) }
        begin
          remove_unused(store, max_days: 0_u16)
          store.list_tree_ids.size.should eq(3)
        ensure
          list_of_directories.each { |directory| File.chmod(directory, 0o755) }
        end
      end
    {% end %}

    describe "when a pass is due" do
      it "waits a day after a pass, and runs again at one day" do
        store = store_three_trees
        remove_unused(store)
        remove_unused(store, max_days: 1_u16)
        store.list_tree_ids.size.should eq(3)

        now = Time.utc
        File.touch(removal_lock_path, now - 1.day)
        store.removal_pass_due?(now).should be_true
        store.removal_pass_due?(now - 1.second).should be_false
        remove_unused(store, max_days: 1_u16)
        store.list_tree_ids.should be_empty
      end

      it "runs again at once after a tree was added" do
        store = store_three_trees
        remove_unused(store)
        store.removal_pass_due?.should be_false

        store_tree(store, "d" * 40, 0.seconds)
        store.removal_pass_due?.should be_true
      end

      it "stays due when a tree is added during the pass" do
        store = store_three_trees
        store.with_removal_pass { store_tree(store, "d" * 40, 0.seconds) }
        store.removal_pass_due?.should be_true
      end

      it "stays due during a pass and after one that was cut short" do
        store = store_three_trees
        expect_raises(Exception, "cut short") do
          store.with_removal_pass do
            store.removal_pass_due?.should be_true
            raise "cut short"
          end
        end
        store.removal_pass_due?.should be_true

        store.with_removal_pass { }
        store.removal_pass_due?.should be_false
      end

      it "runs when the last pass is dated in the future" do
        store = store_three_trees
        now = Time.utc
        File.touch(removal_lock_path, now + 1.second)
        store.removal_pass_due?(now).should be_true
        store.removal_pass_due?(now + 1.second).should be_false
      end

      it "runs after every install when a limit is zero" do
        store = store_three_trees
        remove_unused(store)
        store.removal_pass_due?.should be_false
        remove_unused(store, max_bytes: 0_u64)
        store.list_tree_ids.should be_empty
      end
    end
  end

  describe TreeStore do
    before_each do
      Helpers.rm_rf(store_root)
      TreeStore.forget_trees_used_in_this_run
    end

    describe "#remove_unless_used" do
      context "at the boundary after listing" do
        it "removes a tree with the original timestamp" do
          store = store_three_trees
          tree = store.list_stored_trees.first
          store.remove_unless_used(tree).should be_true
        end
      end

      context "just past the boundary after listing" do
        it "keeps the tree when another reader touched its lock" do
          store = store_three_trees
          tree = store.list_stored_trees.first
          File.touch(lock_path(OLDEST_ID), Time.utc)
          store.remove_unless_used(tree).should be_false
        end
      end

      it "takes the tree away whole and leaves its lock file, marked now" do
        store = store_three_trees
        tree = store.list_stored_trees.first
        tree.tree_id.should eq(OLDEST_ID)
        before_removal = Time.utc

        store.remove_unless_used(tree).should be_true

        File.exists?(store.tree_path(OLDEST_ID)).should be_false
        Dir.children(staging_path).should be_empty
        File.info(lock_path(OLDEST_ID)).modification_time.should be_close(before_removal, 5.seconds)
      end

      it "keeps a tree that was used after it was listed" do
        store = store_three_trees
        tree = store.list_stored_trees.first
        store.verified_digest(OLDEST_ID, ->(_directory : String) { raise "extracted a stored tree" })

        store.remove_unless_used(tree).should be_false
        File.exists?(store.files_path(OLDEST_ID)).should be_true
      end
    end

    it "marks each use of a stored tree without a change its record would notice" do
      store = store_three_trees
      tree_stat = File.info(store.tree_path(OLDEST_ID))

      store.verified_digest(OLDEST_ID, ->(_directory : String) { raise "extracted a stored tree" })

      File.info(lock_path(OLDEST_ID)).modification_time.should be_close(Time.utc, 5.seconds)
      File.info(store.tree_path(OLDEST_ID)).modification_time.should eq(tree_stat.modification_time)
      store.list_stored_trees.last.tree_id.should eq(OLDEST_ID)
      store.verified_digest(OLDEST_ID, ->(_directory : String) { raise "extracted a stored tree" })
    end

    it "starts the idle time of a tree without a lock file now" do
      store = store_three_trees
      File.delete(lock_path(OLDEST_ID))
      store.list_stored_trees.last.tree_id.should eq(OLDEST_ID)
      File.exists?(lock_path(OLDEST_ID)).should be_true
    end

    describe "#remove_idle_lock_files" do
      context "at the boundary of the lock grace period" do
        it "deletes a lock at exactly one day" do
          store = store_three_trees
          now = Time.utc
          gone = lock_path("d" * 40)
          File.touch(gone, now - 1.day)
          store.remove_idle_lock_files(now)
          File.exists?(gone).should be_false
        end
      end

      context "just past the boundary of the lock grace period" do
        it "retains a lock used one second inside the grace period" do
          store = store_three_trees
          now = Time.utc
          gone = lock_path("d" * 40)
          File.touch(gone, now - 1.day + 1.second)
          store.remove_idle_lock_files(now)
          File.exists?(gone).should_not be_false
        end
      end

      it "deletes a lock file a day after its tree went, and no other file" do
        store = store_three_trees
        now = Time.utc
        gone_id = "d" * 40
        recently_gone_id = "e" * 64
        foreign_path = File.join(store_root, "locks", "notes.txt")
        File.touch(lock_path(gone_id), now - 1.day)
        File.touch(lock_path(recently_gone_id), now - 1.day + 1.second)
        File.touch(foreign_path, now - 9.days)

        store.remove_idle_lock_files(now)

        File.exists?(lock_path(gone_id)).should be_false
        File.exists?(lock_path(recently_gone_id)).should be_true
        File.exists?(foreign_path).should be_true
        File.exists?(lock_path(OLDEST_ID)).should be_true
      end
    end

    describe "#remove_all_abandoned_staging" do
      context "at the boundary of a valid staging name" do
        it "removes a staging directory for a full id" do
          store = store_three_trees
          item = File.tempname(OLDEST_ID, nil, dir: staging_path)
          Dir.mkdir(item)
          store.remove_all_abandoned_staging
          File.exists?(item).should be_false
        end
      end

      context "just past the boundary of a valid staging name" do
        it "keeps a staging name one digit short" do
          store = store_three_trees
          item = File.tempname("a" * 39, nil, dir: staging_path)
          Dir.mkdir(item)
          store.remove_all_abandoned_staging
          Dir.children(staging_path).empty?.should be_false
          File.exists?(item).should be_true
        end
      end

      it "removes the leftovers of both id lengths and leaves other names" do
        store = store_three_trees
        {OLDEST_ID, MIDDLE_ID}.each do |tree_id|
          Dir.mkdir_p(File.join(File.tempname(tree_id, nil, dir: staging_path), "files"))
        end
        Dir.mkdir(File.join(staging_path, "a" * 39))

        store.remove_all_abandoned_staging

        Dir.children(staging_path).should eq(["a" * 39])
        store.list_tree_ids.size.should eq(3)
      end
    end

    describe "#disk_bytes" do
      context "at the boundary of the allowed disk size" do
        it "reads exactly one PiB" do
          store = store_three_trees
          File.write(File.join(store.tree_path(OLDEST_ID), "disk_bytes"), "1125899906842624")
          store.disk_bytes(OLDEST_ID).should eq(1_125_899_906_842_624_u64)
        end
      end

      context "just past the boundary of the allowed disk size" do
        it "remeasures a size one byte beyond one PiB" do
          store = store_three_trees
          File.write(File.join(store.tree_path(OLDEST_ID), "disk_bytes"), "1125899906842625")
          store.disk_bytes(OLDEST_ID).should_not eq(1_125_899_906_842_625_u64)
        end
      end

      it "rounds each file up to whole blocks, and counts one for each directory and empty file" do
        store = TreeStore.new(store_root)
        extract = ->(directory : String) do
          {0, 1, 4096, 4097}.each { |size| File.write(File.join(directory, "f#{size}"), "x" * size) }
        end
        store.verified_digest(OLDEST_ID, extract)
        record_blocks = (File.size(File.join(store.tree_path(OLDEST_ID), "record.json")) + 4095) // 4096

        # Two directories, then files of 1, 1, 1 and 2 blocks.
        store.disk_bytes(OLDEST_ID).should eq((2 + 5 + record_blocks) * 4096)
      end

      it "reads the size it kept, and measures again when that is no number" do
        store = store_three_trees
        kept_path = File.join(store.tree_path(OLDEST_ID), "disk_bytes")
        measured = store.disk_bytes(OLDEST_ID)
        File.read(kept_path).should eq(measured.to_s)

        File.delete(kept_path) # measured without the file itself
        store.disk_bytes(OLDEST_ID).should eq(measured)
        {"", "-1", "18446744073709551616"}.each do |unusable|
          File.write(kept_path, unusable)
          store.disk_bytes(OLDEST_ID).should be_close(measured, 4096)
        end
      end

      it "reads a kept size of 1 PiB, and measures again one byte past it" do
        store = store_three_trees
        kept_path = File.join(store.tree_path(OLDEST_ID), "disk_bytes")
        measured = store.disk_bytes(OLDEST_ID)

        File.write(kept_path, "1125899906842624")
        store.disk_bytes(OLDEST_ID).should eq(1_125_899_906_842_624_u64)

        {"1125899906842625", UInt64::MAX.to_s}.each do |oversized|
          File.write(kept_path, oversized)
          store.disk_bytes(OLDEST_ID).should be_close(measured, 4096)
          File.read(kept_path).should eq(store.disk_bytes(OLDEST_ID).to_s)
        end
      end

      it "measures a tree whose size file is a directory" do
        store = store_three_trees
        Dir.mkdir(File.join(store.tree_path(OLDEST_ID), "disk_bytes"))
        measured = store.disk_bytes(NEWEST_ID)
        store.disk_bytes(OLDEST_ID).should be_close(measured, 4096)
      end

      it "is zero for a tree that is not there" do
        TreeStore.new(store_root).disk_bytes(OLDEST_ID).should eq(0)
      end
    end
  end
end
