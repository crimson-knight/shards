require "./spec_helper"
require "../../src/installed_copy_stats"
require "../../src/installed_copy_digests"
require "../support/count_stat_record_reads"

private def copy_path : String
  File.join(tmp_path, "stats_copy")
end

private def stats_path : String
  File.join(tmp_path, Shards::INSTALLED_COPY_STATS_FILENAME)
end

private def write_copy : Nil
  Shards::Helpers.rm_rf(copy_path)
  Dir.mkdir_p(File.join(copy_path, "src"))
  File.write(File.join(copy_path, "shard.yml"), "name: copy\nversion: 1.0.0\n")
  File.write(File.join(copy_path, "src", "copy.cr"), "module Copy\nend\n")
end

module Shards
  describe InstalledCopyStats do
    before_each do
      write_copy
      File.delete?(stats_path)
      InstalledCopyStats.count_of_disk_reads = 0_u32
      InstalledCopyStats.count_of_writes = 0_u32
    end

    {% unless flag?(:win32) %}
      it "returns the recorded digest while every entry keeps its stats" do
        stats = InstalledCopyStats.new(stats_path)
        tree = Checksum.compute_with_stats(copy_path)
        stats.record("copy", tree.digest, tree.list_of_entry_stats)

        InstalledCopyStats.new(stats_path).digest_if_unchanged("copy", copy_path).should eq(tree.digest)
        InstalledCopyStats.new(stats_path).digest_if_unchanged("other", copy_path).should be_nil
      end

      it "returns nil once an entry changed, was added or was removed" do
        stats = InstalledCopyStats.new(stats_path)
        tree = Checksum.compute_with_stats(copy_path)
        stats.record("copy", tree.digest, tree.list_of_entry_stats)

        File.write(File.join(copy_path, "extra.cr"), "")
        stats.digest_if_unchanged("copy", copy_path).should be_nil
        File.delete(File.join(copy_path, "extra.cr"))
        stats.digest_if_unchanged("copy", copy_path).should eq(tree.digest)

        File.delete(File.join(copy_path, "src", "copy.cr"))
        stats.digest_if_unchanged("copy", copy_path).should be_nil
      end

      it "reads the file once per install, writes once per changed copy and keeps its own writes" do
        tree = Checksum.compute_with_stats(copy_path)
        InstalledCopyStats.new(stats_path).record("copy", tree.digest, tree.list_of_entry_stats)
        InstalledCopyStats.count_of_disk_reads = 0_u32
        InstalledCopyStats.count_of_writes = 0_u32

        InstalledCopyDigests.remember_during do
          3.times { InstalledCopyStats.new(stats_path).digest_if_unchanged("copy", copy_path).should eq(tree.digest) }
          InstalledCopyStats.count_of_disk_reads.should eq(1)
          InstalledCopyStats.count_of_writes.should eq(0)

          InstalledCopyStats.new(stats_path).record("second", tree.digest, tree.list_of_entry_stats)
          InstalledCopyStats.count_of_writes.should eq(1)
          InstalledCopyStats.new(stats_path).digest_if_unchanged("second", copy_path).should eq(tree.digest)
          InstalledCopyStats.new(stats_path).forget("copy")
          InstalledCopyStats.count_of_writes.should eq(2)
          InstalledCopyStats.new(stats_path).digest_if_unchanged("copy", copy_path).should be_nil
          InstalledCopyStats.count_of_disk_reads.should eq(1)
        end

        InstalledCopyStats.new(stats_path).digest_if_unchanged("second", copy_path).should eq(tree.digest)
        InstalledCopyStats.count_of_disk_reads.should eq(2)
      end

      it "keeps the mark another process wrote during this install" do
        tree = Checksum.compute_with_stats(copy_path)
        InstalledCopyStats.new(stats_path).record("copy", tree.digest, tree.list_of_entry_stats)
        # What a second install in this project leaves once it runs a script.
        other_path = File.join(tmp_path, "marked_by_another_process")
        InstalledCopyStats.new(other_path).record_that_a_dependency_script_runs
        marked = File.read(other_path)

        InstalledCopyDigests.remember_during do
          stats = InstalledCopyStats.new(stats_path)
          stats.digest_if_unchanged("copy", copy_path).should eq(tree.digest)
          File.rename(other_path, stats_path)
          InstalledCopyStats.count_of_disk_reads = 0_u32

          stats.record("second", tree.digest, tree.list_of_entry_stats)
          stats.forget("copy")

          InstalledCopyStats.count_of_disk_reads.should eq(1)
          stats.a_dependency_script_has_run?.should be_true
          stats.digest_if_unchanged("copy", copy_path).should be_nil
          File.read(stats_path).should eq(marked)
        end
      end

      it "keeps the mark another process wrote right after this install's own write" do
        tree = Checksum.compute_with_stats(copy_path)
        other_path = File.join(tmp_path, "marked_by_another_process")
        InstalledCopyStats.new(other_path).record_that_a_dependency_script_runs
        marked = File.read(other_path)

        InstalledCopyDigests.remember_during do
          stats = InstalledCopyStats.new(stats_path)
          InstalledCopyStats.after_rename = -> { File.rename(other_path, stats_path) }
          stats.record("first", tree.digest, tree.list_of_entry_stats)
          InstalledCopyStats.after_rename = nil

          stats.record("second", tree.digest, tree.list_of_entry_stats)

          stats.a_dependency_script_has_run?.should be_true
          File.read(stats_path).should eq(marked)
        end
      ensure
        InstalledCopyStats.after_rename = nil
      end

      it "reads the file again when another process rewrote it in place right after this install's own write" do
        tree = Checksum.compute_with_stats(copy_path)
        other_path = File.join(tmp_path, "marked_by_another_process")
        InstalledCopyStats.new(other_path).record_that_a_dependency_script_runs
        marked = File.read(other_path)

        InstalledCopyDigests.remember_during do
          stats = InstalledCopyStats.new(stats_path)
          InstalledCopyStats.after_rename = -> { File.write(stats_path, marked) }
          stats.record("first", tree.digest, tree.list_of_entry_stats)
          InstalledCopyStats.after_rename = nil

          stats.record("second", tree.digest, tree.list_of_entry_stats)

          stats.a_dependency_script_has_run?.should be_true
          File.read(stats_path).should eq(marked)
        end
      ensure
        InstalledCopyStats.after_rename = nil
      end

      it "reads no records once the file is deleted during an install" do
        tree = Checksum.compute_with_stats(copy_path)
        InstalledCopyDigests.remember_during do
          stats = InstalledCopyStats.new(stats_path)
          stats.record("copy", tree.digest, tree.list_of_entry_stats)
          File.delete(stats_path)
          stats.digest_if_unchanged("copy", copy_path).should be_nil
        end
      end

      it "keeps nothing it could not write because the install directory is gone" do
        directory = File.join(tmp_path, "stats_lib")
        path = File.join(directory, INSTALLED_COPY_STATS_FILENAME)
        tree = Checksum.compute_with_stats(copy_path)
        Dir.mkdir_p(directory)
        InstalledCopyDigests.remember_during do
          stats = InstalledCopyStats.new(path)
          stats.record("copy", tree.digest, tree.list_of_entry_stats)
          Shards::Helpers.rm_rf(directory)

          stats.record("second", tree.digest, tree.list_of_entry_stats)

          Dir.exists?(directory).should be_false
          stats.digest_if_unchanged("copy", copy_path).should be_nil
          stats.digest_if_unchanged("second", copy_path).should be_nil
        end
      end

      it "skips a record it cannot save and reads the file from disk after it, and raises for a mark it cannot save" do
        directory = File.join(tmp_path, "read_only_lib")
        path = File.join(directory, INSTALLED_COPY_STATS_FILENAME)
        tree = Checksum.compute_with_stats(copy_path)
        Dir.mkdir_p(directory)
        begin
          InstalledCopyDigests.remember_during do
            stats = InstalledCopyStats.new(path)
            stats.record("copy", tree.digest, tree.list_of_entry_stats)
            InstalledCopyStats.count_of_disk_reads = 0_u32
            File.chmod(directory, 0o555)

            stats.record("second", tree.digest, tree.list_of_entry_stats)

            InstalledCopyStats.count_of_disk_reads.should eq(0)
            stats.digest_if_unchanged("second", copy_path).should be_nil
            InstalledCopyStats.count_of_disk_reads.should eq(1)
            stats.digest_if_unchanged("copy", copy_path).should eq(tree.digest)
            InstalledCopyStats.count_of_disk_reads.should eq(1)

            expect_raises(File::Error) { stats.record_that_a_dependency_script_runs }
          end
          Dir.children(directory).should eq([INSTALLED_COPY_STATS_FILENAME])
        ensure
          File.chmod(directory, 0o755)
          Shards::Helpers.rm_rf(directory)
        end
      end

      it "reads the file afresh once a script started" do
        tree = Checksum.compute_with_stats(copy_path)
        InstalledCopyDigests.remember_during do
          InstalledCopyStats.new(stats_path).record("copy", tree.digest, tree.list_of_entry_stats)
          InstalledCopyDigests.stop_remembering
          File.delete(stats_path)
          InstalledCopyStats.new(stats_path).digest_if_unchanged("copy", copy_path).should be_nil
        end
      end

      it "keeps other copies' records when one is recorded or forgotten" do
        stats = InstalledCopyStats.new(stats_path)
        tree = Checksum.compute_with_stats(copy_path)
        stats.record("first", tree.digest, tree.list_of_entry_stats)
        stats.record("second", tree.digest, tree.list_of_entry_stats)

        stats.forget("first")

        stats.digest_if_unchanged("first", copy_path).should be_nil
        stats.digest_if_unchanged("second", copy_path).should eq(tree.digest)
      end
    {% end %}

    {% unless flag?(:win32) %}
      it "drops a copy's record when no stats are given" do
        stats = InstalledCopyStats.new(stats_path)
        tree = Checksum.compute_with_stats(copy_path)
        stats.record("copy", tree.digest, tree.list_of_entry_stats)
        stats.digest_if_unchanged("copy", copy_path).should eq(tree.digest)

        stats.record("copy", tree.digest, nil)

        stats.digest_if_unchanged("copy", copy_path).should be_nil
        File.read(stats_path).should_not contain(%("copy"))
      end
    {% end %}

    it "vouches for nothing, and records nothing more, when the file is not JSON or holds another format" do
      tree = Checksum.compute_with_stats(copy_path)
      File.write(stats_path, "{")
      stats = InstalledCopyStats.new(stats_path)
      stats.digest_if_unchanged("copy", copy_path).should be_nil
      stats.a_dependency_script_has_run?.should be_true
      stats.record("copy", tree.digest, tree.list_of_entry_stats)
      File.read(stats_path).should eq("{")

      # Windows keeps no stats, so nothing is recorded there to change.
      {% unless flag?(:win32) %}
        File.delete(stats_path)
        stats.record("copy", tree.digest, tree.list_of_entry_stats)
        document = File.read(stats_path)
        File.write(stats_path, document.sub(%("format_version":#{InstalledCopyStats::FORMAT_VERSION}), %("format_version":#{InstalledCopyStats::FORMAT_VERSION + 1})))
        stats.digest_if_unchanged("copy", copy_path).should be_nil
        stats.a_dependency_script_has_run?.should be_true
      {% end %}
    end

    it "reads no script run for a missing file" do
      InstalledCopyStats.new(stats_path).a_dependency_script_has_run?.should be_false
    end

    {% unless flag?(:win32) %}
      it "drops every record once a dependency script runs, and records none after that" do
        stats = InstalledCopyStats.new(stats_path)
        tree = Checksum.compute_with_stats(copy_path)
        stats.record("first", tree.digest, tree.list_of_entry_stats)
        stats.a_dependency_script_has_run?.should be_false

        stats.record_that_a_dependency_script_runs

        stats.a_dependency_script_has_run?.should be_true
        stats.digest_if_unchanged("first", copy_path).should be_nil
        stats.record("second", tree.digest, tree.list_of_entry_stats)
        stats.digest_if_unchanged("second", copy_path).should be_nil
        stats.forget("first")
        stats.a_dependency_script_has_run?.should be_true
      end
    {% end %}

    it "writes nothing when the install directory is missing" do
      missing = File.join(tmp_path, "missing_install", INSTALLED_COPY_STATS_FILENAME)
      tree = Checksum.compute_with_stats(copy_path)

      InstalledCopyStats.new(missing).record("copy", tree.digest, tree.list_of_entry_stats)

      File.exists?(File.dirname(missing)).should be_false
    end
  end
end
