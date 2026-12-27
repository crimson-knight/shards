require "./spec_helper"
require "../../src/tree_store"
require "../support/test_volume"

module Shards
  describe StoreLocations do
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
    {% end %}
  end
end
