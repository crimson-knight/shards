require "./spec_helper"
require "../../src/tree_store"
require "../support/count_tree_hashes"

private SHA1_TREE_ID   = "a" * 40
private SHA256_TREE_ID = "b" * 64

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

module Shards
  describe TreeStore do
    before_each do
      Helpers.rm_rf(store_root)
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
