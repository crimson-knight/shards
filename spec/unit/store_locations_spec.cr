require "./spec_helper"
require "../../src/tree_store"
require "../support/test_volume"
require "../support/store_location_walk"

# Compare the production answers with one permitted interval. The same
# observations and interval form the solver's counterexample question.
private def verify_location_rule(rule : String, first : UInt64, last : UInt64,
                                 observations : Array(Tuple(UInt64, Bool)), environment : ENV.class = ENV) : Nil
  if directory = environment["MINECART_LOCATION_PROOF"]?
    checks = observations.map do |input, actual|
      "(xor #{actual} (and (<= #{first} #{input}) (<= #{input} #{last})))"
    end
    File.write(File.join(directory, "#{rule}.smt2"), <<-SMT
      ; #{rule}
      (set-logic QF_LIA)
      (assert (or #{checks.join("\n  ")}))
      (check-sat)
      SMT
    )
  end
  observations.each do |input, actual|
    expected = first <= input <= last
    fail "#{rule} at #{input}, expected #{expected}, got #{actual}" unless actual == expected
  end
end

module Shards
  describe Shards::StoreLocations::Rules do
    describe ".automatic?" do
      it "allows only automatic writers to publish" do
        rows = [] of Tuple(UInt64, Bool)
        4_u8.times do |bits|
          actual = StoreLocations::Rules.automatic?(bits.bit(0) == 1, bits.bit(1) == 1)
          rows << {bits.to_u64, actual}
        end
        verify_location_rule("Only an automatic writer publishes", 1_u64, 1_u64, rows)
      end

      context "at the boundary of a default write" do
        it "publishes the physical location" do
          StoreLocations::Rules.automatic?(true, false).should be_true
        end
      end

      context "just past the boundary of a default write" do
        it "preserves the report on a survey and an override" do
          StoreLocations::Rules.automatic?(false, false).should be_false
          StoreLocations::Rules.automatic?(true, true).should be_false
        end
      end
    end

    describe ".current?" do
      it "keeps a saved file only when all three observations match" do
        rows = [] of Tuple(UInt64, Bool)
        8_u8.times do |bits|
          actual = StoreLocations::Rules.current?(bits.bit(0) == 1, bits.bit(1) == 1, bits.bit(2) == 1)
          rows << {bits.to_u64, actual}
        end
        verify_location_rule("A current report matches tree mirrors and reason", 7_u64, 7_u64, rows)
      end

      context "at the boundary of an identical record" do
        it "accepts all three matching fields" do
          StoreLocations::Rules.current?(true, true, true).should be_true
        end
      end

      context "just past the boundary of an identical record" do
        it "rejects a single missing observation" do
          StoreLocations::Rules.current?(false, true, true).should be_false
          StoreLocations::Rules.current?(true, false, true).should be_false
          StoreLocations::Rules.current?(true, true, false).should be_false
        end
      end
    end

    describe ".trusted?" do
      it "checks the entry kind, owner and write permissions together" do
        rows = [] of Tuple(UInt64, Bool)
        8_u8.times do |bits|
          actual = StoreLocations::Rules.trusted?(bits.bit(0) == 1, bits.bit(1) == 1, bits.bit(2) == 1)
          rows << {bits.to_u64, actual}
        end
        verify_location_rule("Only an owned private entry of the right kind is trusted", 3_u64, 3_u64, rows)
      end

      context "at the boundary of a trusted entry" do
        it "allows a matching kind owned by this account" do
          StoreLocations::Rules.trusted?(true, true, false).should be_true
        end
      end

      context "just past the boundary of a trusted entry" do
        it "rejects each absent guarantee" do
          StoreLocations::Rules.trusted?(false, true, false).should be_false
          StoreLocations::Rules.trusted?(true, false, false).should be_false
          StoreLocations::Rules.trusted?(true, true, true).should be_false
        end
      end
    end

    describe ".readable?" do
      it "checks the size from the filesystem before reading" do
        rows = [0_u64, 1_u64, 2_u64, 3_u64, 1_048_575_u64, 1_048_576_u64, 1_048_577_u64, UInt64::MAX].map do |size|
          {size, StoreLocations::Rules.readable?(size)}
        end
        verify_location_rule("Input holds one object within one MiB", 2_u64, 1_048_576_u64, rows)
      end

      context "at the boundary of readable input" do
        it "accepts the smallest object and exactly one MiB" do
          StoreLocations::Rules.readable?(2_u64).should be_true
          StoreLocations::Rules.readable?(1_048_576_u64).should be_true
        end
      end

      context "just past the boundary of readable input" do
        it "rejects empty, one byte and oversized files" do
          StoreLocations::Rules.readable?(0_u64).should be_false
          StoreLocations::Rules.readable?(1_u64).should be_false
          StoreLocations::Rules.readable?(1_048_577_u64).should be_false
        end
      end
    end

    describe ".fits?" do
      it "reserves a byte for the newline" do
        rows = [0_u32, 1_u32, 2_u32, 1_048_574_u32, 1_048_575_u32, 1_048_576_u32, UInt32::MAX].map do |size|
          {size.to_u64, StoreLocations::Rules.fits?(size)}
        end
        verify_location_rule("The report fits with its final newline", 0_u64, 1_048_575_u64, rows)
      end

      context "at the boundary of output capacity" do
        it "leaves room for exactly one newline" do
          StoreLocations::Rules.fits?(1_048_575_u32).should be_true
        end
      end

      context "just past the boundary of output capacity" do
        it "refuses the first size that leaves no room for the newline" do
          StoreLocations::Rules.fits?(1_048_576_u32).should be_false
        end
      end
    end
  end

  describe StoreLocations do
    describe ".new" do
      it "decodes every owned key to its concrete type and preserves other settings" do
        json = %({"minecart_trees":{"/":"/trees"},"minecart_mirrors":"/mirror","minecart_reason":"saved","git":null})
        report = StoreLocations.from_json(json)
        report.minecart_trees.should eq({"/" => "/trees"})
        report.minecart_mirrors.should eq("/mirror")
        report.minecart_reason.should eq("saved")
        StoreLocations.from_json(report.to_json).json_unmapped["git"].as_nil.should be_nil
      end

      context "at the boundary of missing settings" do
        it "accepts a complete empty object through a pull parser and an IO" do
          report = StoreLocations.new(JSON::PullParser.new("{}"))
          report.minecart_trees.should be_empty
          report.minecart_mirrors.should be_empty
          report.minecart_reason.should be_empty
          StoreLocations.from_json(IO::Memory.new("{}")).to_json.should eq(report.to_json)
        end
      end

      context "just past the boundary of a typed setting" do
        {"minecart_trees", "minecart_mirrors", "minecart_reason"}.each do |key|
          {"null", "42", "false", "[]"}.each do |wrong|
            it "rejects #{wrong} for #{key} while parsing the object" do
              text = %({"git":null,"#{key}":#{wrong}})
              failure = expect_raises(JSON::SerializableError) { StoreLocations.from_json(text) }
              failure.attribute.should eq(key)
              failure.message.to_s.should contain("StoreLocations##{key}")
            end
          end
        end
      end
    end

    describe "#record" do
      context "at the boundary of the first volume" do
        it "adds the missing key once" do
          report = StoreLocations.new
          report.minecart_trees["/"]?.should be_nil
          report.record("/", "/trees", "/mirrors").should be_true
          report.minecart_trees["/"].should eq("/trees")
        end
      end

      context "just past the boundary of the first volume" do
        it "keeps the existing file for an identical report" do
          report = StoreLocations.new
          report.record("/", "/trees", "/mirrors").should be_true
          report.record("/", "/trees", "/mirrors").should be_false
          report.minecart_trees.size.should eq(1)
        end
      end

      it "agrees with a fresh report after each single change and move with replacement" do
        StoreLocationWalk.new.perform.should eq({65_u8, 2872_u16})
      end

      it "reports each fresh selection across ordered volume changes" do
        volumes = ["/A", "/B", "/C", "/D"]
        [0_u8, 1_u8, 2_u8, 3_u8, 4_u8].each do |size|
          # The standard iterator uses a negative sentinel for the empty order.
          volumes.each_permutation(size.to_i32) do |order|
            locations = StoreLocations.new
            expected = {} of String => String
            order.each do |volume|
              locations.record(volume, "#{volume}/trees", "/mirrors").should be_true
              expected[volume] = "#{volume}/trees"
            end
            volumes.each do |volume|
              copy = StoreLocations.from_json(locations.to_json)
              copy.minecart_trees.should eq(expected)
              copy.record(volume, "/replacement", "/new").should be_true
              copy.record(volume, "/replacement", "/new").should be_false
              volumes.each do |key|
                copy.minecart_trees[key]?.should eq(key == volume ? "/replacement" : expected[key]?)
              end
              copy.minecart_mirrors.should eq("/new")
              locations.minecart_trees.should eq(expected)
            end
          end
        end
      end
    end
    {% unless flag?(:windows) %}
      describe ".publish" do
        context "just past the boundary of valid settings" do
          {
            "empty input"         => "",
            "one byte"            => "{",
            "invalid UTF-8"       => String.new(Bytes[0x7b, 0x22, 0xff, 0x22, 0x3a, 0x31, 0x7d]),
            "null trees"          => %({"minecart_trees":null}),
            "null mirrors"        => %({"minecart_mirrors":null}),
            "null reason"         => %({"minecart_reason":null}),
            "a non-string tree"   => %({"minecart_trees":{"/":null}}),
            "a non-string path"   => %({"minecart_mirrors":[]}),
            "a non-string reason" => %({"minecart_reason":false}),
          }.each do |label, bytes|
            it "preserves the bytes and file identity for #{label}" do
              Shards.with_test_volume do
                path = ENV["AGENTC_STORES_FILE"]
                Dir.mkdir_p(File.dirname(path))
                File.write(path, bytes)
                original = File.info(path)
                StoreLocations.publish("/", "/trees", "/mirrors")
                File.info(path).same_file?(original).should be_true
                File.read(path).should eq(bytes)
              end
            end
          end
        end

        context "at the boundary of an empty report" do
          it "fills the two-byte object and preserves the old open file" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              Dir.mkdir_p(File.dirname(path))
              File.write(path, "{}")
              File.open(path) do |original|
                StoreLocations.publish("/", "/trees", "/mirrors")
                File.info(path).same_file?(original.info).should be_false
                original.read_string(2).should eq("{}")
                report = StoreLocations.from_json(File.read(path))
                report.minecart_trees.should eq({"/" => "/trees"})
                report.minecart_mirrors.should eq("/mirrors")
                report.minecart_reason.should eq(StoreLocations::REASON)
                File.info(path).permissions.value.should eq(0o600)
              end
            end
          end
        end

        context "at the boundary of a complete output" do
          it "writes one MiB including the final newline and refuses one more byte" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              initial = StoreLocations.new
              initial.record("/", "/trees", "/mirrors")
              extra = 1_048_575 - initial.to_json.bytesize
              trees = "/trees" + "x" * extra
              StoreLocations.publish("/", trees, "/mirrors")
              original = File.info(path)
              original.size.should eq(1_048_576)
              bytes = File.read(path)
              bytes.ends_with?('\n').should be_true
              StoreLocations.from_json(bytes).minecart_trees["/"].should eq(trees)
              StoreLocations.publish("/", trees + "x", "/mirrors")
              File.info(path).same_file?(original).should be_true
              File.read(path).should eq(bytes)
            end
          end
        end
      end

      describe ".destination" do
        context "at the boundary of an explicit report" do
          it "accepts an absolute filename, or derives the path from HOME" do
            StoreLocations.destination("/x", nil).should eq("/x")
            StoreLocations.destination("/x", "/ignored").should eq("/x")
            StoreLocations.destination(nil, "/me").should eq("/me/.config/agentc/stores.json")
          end

          it "uses the account default only when the explicit path is absent" do
            Shards.with_test_volume do
              saved_home = ENV["HOME"]?
              begin
                ENV["HOME"] = tmp_path
                ENV.delete("AGENTC_STORES_FILE")
                path = File.join(tmp_path, ".config/agentc/stores.json")
                File.exists?(path).should be_false
                StoreLocations.publish("/", "/trees", "/mirrors")
                before = File.info(path)
                StoreLocations.from_json(File.read(path)).minecart_trees["/"].should eq("/trees")
                ENV["AGENTC_STORES_FILE"] = ""
                StoreLocations.publish("/", "/changed", "/mirrors")
                File.info(path).same_file?(before).should be_true
                ENV.delete("AGENTC_STORES_FILE")
                ENV.delete("HOME")
                StoreLocations.publish("/", "/other", "/mirrors")
                File.info(path).same_file?(before).should be_true
              ensure
                ENV["HOME"] = saved_home
              end
            end
          end
        end

        context "just past the boundary of an explicit report" do
          it "refuses a directory, invalid path or absent account path before locking" do
            {"", "/", "//", "relative", "/one/../two", "/one/./two", "/one//two", "/one/", "/a\0b"}.each do |path|
              StoreLocations.destination(path, "/fallback").should be_nil
            end
            StoreLocations.destination(nil, nil).should be_nil
            StoreLocations.destination(nil, "").should be_nil
            StoreLocations.destination(nil, "relative").should be_nil
          end
        end
      end

      describe ".with_current_lock" do
        context "at the boundary of a write" do
          it "excludes a second account tool only during the update" do
            Shards.with_test_volume do
              lock = File.join(tmp_path, "stores.lock")
              File.open(lock, "a", 0o600) do |guard|
                other_can_read = -> {
                  Process.run("perl", ["-e", %q(use Fcntl qw(:flock); open(my $guard, ">>", $ARGV[0]) or die; exit(flock($guard, LOCK_SH | LOCK_NB) ? 0 : 1);), lock]).exit_code?
                }
                other_can_read.call.should eq(0)
                visited = false
                StoreLocations.with_current_lock(guard, lock) do
                  other_can_read.call.should eq(1)
                  visited = true
                end
                visited.should be_true
                other_can_read.call.should eq(0)
              end
            end
          end
        end

        context "just past the boundary of a write" do
          it "treats an unlinked lock as obsolete before running any update" do
            Shards.with_test_volume do
              lock = File.join(tmp_path, "gone.lock")
              File.open(lock, "a", 0o600) do |guard|
                File.info(lock).same_file?(guard.info).should be_true
                File.delete(lock)
                StoreLocations.with_current_lock(guard, lock) { fail "An unlinked guard authorized an update" }
                File.exists?(lock).should be_false
              end
            end
          end

          it "refuses a lock replaced between open and acquisition" do
            Shards.with_test_volume do
              lock = File.join(tmp_path, "stores.lock")
              File.open(lock, "a", 0o600) do |guard|
                guard.info.same_file?(File.info(lock)).should be_true
                File.rename(lock, "#{lock}.old")
                File.write(lock, "new")
                guard.info.same_file?(File.info(lock)).should be_false
                StoreLocations.with_current_lock(guard, lock) { fail "A stale handle authorized a write" }
                File.read(lock).should eq("new")
                File.info("#{lock}.old").same_file?(guard.info).should be_true
              end
            end
          end
        end
      end

      describe ".publish" do
        context "just past the boundary of private files" do
          {"parent", "lock", "settings"}.each do |entry|
            {0o020_u16, 0o002_u16}.each do |permission|
              it "protects a shared #{entry} with extra write bit #{permission}" do
                Shards.with_test_volume do
                  path = ENV["AGENTC_STORES_FILE"]
                  parent = File.dirname(path)
                  lock = "#{path}.lock"
                  Dir.mkdir_p(parent)
                  File.write(lock, "")
                  File.write(path, "{}")
                  case entry
                  when "parent"   then File.chmod(parent, 0o700_u16 | permission)
                  when "lock"     then File.chmod(lock, 0o600_u16 | permission)
                  when "settings" then File.chmod(path, 0o600_u16 | permission)
                  end
                  original = File.info(path)
                  StoreLocations.publish("/", "/trees", "/mirrors")
                  File.read(path).should eq("{}")
                  File.info(path).same_file?(original).should be_true
                end
              end
            end
          end
        end

        context "at the boundary of a saved selection" do
          it "restores the current reason even when only the reason changed" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              StoreLocations.publish("/", "/trees", "/mirrors")
              expected = File.read(path)
              File.write(path, expected.sub(StoreLocations::REASON, "prior reason"))
              original = File.info(path)
              StoreLocations.publish("/", "/trees", "/mirrors")
              File.info(path).same_file?(original).should be_false
              File.read(path).should eq(expected)
              File.write(path, %({"minecart_trees":{"/":"/trees"},"minecart_mirrors":"/mirrors"}))
              StoreLocations.publish("/", "/trees", "/mirrors")
              File.read(path).should eq(expected)
            end
          end

          it "refreshes a mirror change with a fixed tree and preserves sibling fields" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              Dir.mkdir_p(File.dirname(path))
              File.write(path, %({"git":"/one","peer":null}))
              StoreLocations.publish("/", "/trees", "/mirrors")
              before = File.info(path)
              StoreLocations.publish("/", "/trees", "/next")
              File.info(path).same_file?(before).should be_false
              record = StoreLocations.from_json(File.read(path))
              record.minecart_trees.should eq({"/" => "/trees"})
              record.minecart_mirrors.should eq("/next")
              record.json_unmapped["git"].as_s.should eq("/one")
              record.json_unmapped["peer"].as_nil.should be_nil
              fixed = File.info(path)
              StoreLocations.publish("/", "/trees", "/next")
              File.info(path).same_file?(fixed).should be_true
            end
          end
        end
      end

      describe TreeStore do
        context "when a project changes volumes" do
          it "checks the directory after a removal, rename, move and replacement" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              prefix = File.realpath(tmp_path)
              first = File.join(prefix, "first")
              second = File.join(prefix, "second")
              project = File.join(first, "project")
              renamed = File.join(first, "renamed")
              moved = File.join(second, "renamed")
              Dir.mkdir_p(project)
              Dir.mkdir_p(second)
              first_root = File.join(first, "shards-cache/minecart-trees")
              second_root = File.join(second, "shards-cache/minecart-trees")
              TreeStore.in_existing_cache(project, prefix).should be_nil
              TreeStore.in_cache(project, prefix).root.should eq(first_root)
              File.open(path) do |initial|
                expected = File.read(path)
                File.rename(project, renamed)
                TreeStore.in_cache(renamed, prefix).root.should eq(first_root)
                File.info(path).same_file?(initial.info).should be_true
                Dir.delete(File.dirname(first_root))
                TreeStore.in_existing_cache(renamed, prefix).should be_nil
                File.read(path).should eq(expected)
                TreeStore.in_cache(renamed, prefix).root.should eq(first_root)
                File.info(path).same_file?(initial.info).should be_true
                File.rename(renamed, moved)
                TreeStore.in_existing_cache(moved, prefix).should be_nil
                File.read(path).should eq(expected)
                TreeStore.in_cache(moved, prefix).root.should eq(second_root)
                File.info(path).same_file?(initial.info).should be_false
                initial.read_string(expected.bytesize).should eq(expected)
                after = StoreLocations.from_json(File.read(path))
                after.minecart_trees.should eq({first => first_root, second => second_root})
              end

              second_cache = File.dirname(second_root)
              File.chmod(second_cache, 0o722)
              fallback = File.join(Shards.cache_path, "minecart-trees")
              TreeStore.in_cache(moved, prefix).root.should eq(fallback)
              stale = StoreLocations.from_json(File.read(path))
              stale.minecart_trees.should eq({first => first_root, second => fallback})
              File.chmod(second_cache, 0o700)
              TreeStore.in_cache(moved, prefix).root.should eq(second_root)
              restored = StoreLocations.from_json(File.read(path))
              restored.minecart_trees.should eq({first => first_root, second => second_root})

              File.delete(path)
              TreeStore.in_existing_cache(moved, prefix).try(&.root).should eq(second_root)
              File.exists?(path).should be_false
              TreeStore.in_cache(moved, prefix).root.should eq(second_root)
              StoreLocations.from_json(File.read(path)).minecart_trees.should eq({second => second_root})
            end
          end
        end

        it "reports the physical volume on first write, leaving surveys and overrides private" do
          Shards.with_test_volume do
            path = ENV["AGENTC_STORES_FILE"]
            drive = File.join(tmp_path, "scratch")
            Dir.mkdir_p(drive)
            prefix = File.realpath(tmp_path)
            project = File.join(tmp_path, "alias")
            File.symlink(File.realpath(drive), project)
            install = File.join(project, "missing", "lib")
            TreeStore.in_existing_cache(install, prefix).should be_nil
            File.exists?(path).should be_false
            ENV["SHARDS_CACHE_PATH"] = File.join(tmp_path, "explicit")
            TreeStore.in_cache(install, prefix).root.should eq(File.join(tmp_path, "explicit/minecart-trees"))
            File.exists?(path).should be_false
            ENV.delete("SHARDS_CACHE_PATH")
            root = TreeStore.in_cache(install, prefix).root
            root.should eq(File.join(File.realpath(drive), "shards-cache/minecart-trees"))
            report = StoreLocations.from_json(File.read(path))
            report.minecart_mirrors.should eq(Shards.cache_path)
            report.minecart_trees.should eq({File.realpath(drive) => root})
            initial = File.info(path)
            TreeStore.in_cache(install, prefix)
            File.info(path).same_file?(initial).should be_true
            TreeStore.in_cache(install, "")
            updated = StoreLocations.from_json(File.read(path))
            updated.minecart_trees.should eq({File.realpath(drive) => root, "/" => File.join(Shards.cache_path, "minecart-trees")})
          end
        end
      end

      describe ".publish" do
        context "at the boundary of an existing report" do
          it "retains Git settings and accepts exactly one MiB of input" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              Dir.mkdir_p(File.dirname(path))
              git = %({"git":"/store","minecart_trees":{"/A":"/old"}})
              limit = git + " " * (1_048_576 - git.bytesize)
              File.write(path, limit)
              StoreLocations.publish("/B", "/new", "/mirrors")
              row = StoreLocations.from_json(File.read(path))
              row.json_unmapped["git"].as_s.should eq("/store")
              row.minecart_trees.should eq({"/A" => "/old", "/B" => "/new"})
              [limit + " ", "{", "[]", %({"minecart_trees":42})].each do |invalid|
                File.write(path, invalid)
                StoreLocations.publish("/B", "/new", "/mirrors")
                File.read(path).should eq(invalid)
              end
            end
          end
        end

        context "just past the boundary of a trusted account" do
          it "preserves linked and untrusted settings" do
            Shards.with_test_volume do
              path = ENV["AGENTC_STORES_FILE"]
              parent = File.dirname(path)
              target = File.join(tmp_path, "private")
              Dir.mkdir_p(target)
              File.symlink(File.realpath(target), parent)
              StoreLocations.publish("/", "/trees", "/mirrors")
              File.exists?(path).should be_false
              File.delete(parent)
              Dir.mkdir_p(parent)
              other = File.join(target, "other")
              File.write(other, "{}")
              [path, "#{path}.lock"].each do |link|
                File.symlink(File.realpath(other), link)
                StoreLocations.publish("/", "/trees", "/mirrors")
                File.read(other).should eq("{}")
                File.exists?(path).should eq(link == path)
                File.delete(link)
                File.delete?("#{path}.lock")
              end
              File.write(path, "{}")
              File.chmod(path, 0o622)
              StoreLocations.publish("/", "/trees", "/mirrors")
              File.read(path).should eq("{}")
            end
          end
        end
      end
    {% end %}
  end
end
