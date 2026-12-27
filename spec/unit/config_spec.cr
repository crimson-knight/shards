require "./spec_helper"
require "../support/test_volume"

module Shards
  # Restores the configured compiler after checking the environment fallback.
  def self.with_fresh_version(& : ->) : Nil
    previous = @@crystal_version
    begin
      @@crystal_version = nil
      yield
    ensure
      @@crystal_version = previous
    end
  end
end

private def with_setting(name : String, value : String?, & : ->) : Nil
  before = ENV[name]?
  ENV[name] = value
  begin
    yield
  ensure
    ENV[name] = before
  end
end

describe Shards do
  describe ".global_override_filename" do
    it "expands a supplied path" do
      with_setting("SHARDS_OVERRIDE", "config.yml") do
        Shards.global_override_filename.should eq(File.expand_path("config.yml"))
      end
    end

    context "at the boundary of a present value" do
      it "expands an empty value as a path" do
        with_setting("SHARDS_OVERRIDE", "") { Shards.global_override_filename.should eq(File.expand_path("")) }
      end
    end

    context "just past the boundary of a present value" do
      it "has no path for an unset override" do
        with_setting("SHARDS_OVERRIDE", nil) { Shards.global_override_filename.should be_nil }
      end
    end
  end

  describe ".crystal_version" do
    it "keeps the compiler's normal version" do
      Shards.with_fresh_version do
        with_setting("CRYSTAL_VERSION", "1.22.3") { Shards.crystal_version.should eq("1.22.3") }
      end
    end

    context "at the boundary of a prerelease" do
      it "removes a single suffix" do
        Shards.with_fresh_version do
          with_setting("CRYSTAL_VERSION", "1.22.3-a") { Shards.crystal_version.should eq("1.22.3") }
        end
      end
    end

    context "just past the boundary of a prerelease" do
      it "keeps an incomplete suffix intact" do
        Shards.with_fresh_version do
          with_setting("CRYSTAL_VERSION", "1.22.3-") do
            Shards.crystal_version.should_not eq("1.22.3")
            Shards.crystal_version.should eq("1.22.3-")
          end
        end
      end
    end
  end

  it "prefers Minecart config and state paths when both names exist" do
    directory = File.join(tmp_path, "config-path-precedence")
    Dir.mkdir_p(directory)
    File.write(File.join(directory, ".minecart-policy.yml"), "version: 1\n")
    File.write(File.join(directory, ".shards-policy.yml"), "version: 1\n")
    Dir.mkdir_p(File.join(directory, ".minecart"))
    Dir.mkdir_p(File.join(directory, ".shards"))

    Shards.config_file_path(directory, ".minecart-policy.yml", ".shards-policy.yml")
      .should eq(File.join(directory, ".minecart-policy.yml"))
    Shards.state_directory_path(directory).should eq(File.join(directory, ".minecart"))
  end

  it "falls back to legacy config and state paths" do
    directory = File.join(tmp_path, "legacy-path-fallback")
    Dir.mkdir_p(directory)
    File.write(File.join(directory, ".shards-policy.yml"), "version: 1\n")
    Dir.mkdir_p(File.join(directory, ".shards"))

    Shards.config_file_path(directory, ".minecart-policy.yml", ".shards-policy.yml")
      .should eq(File.join(directory, ".shards-policy.yml"))
    Shards.state_directory_path(directory).should eq(File.join(directory, ".shards"))
  end

  it "uses Minecart state for a new project" do
    directory = File.join(tmp_path, "new-state-path")
    Dir.mkdir_p(directory)

    Shards.state_directory_path(directory).should eq(File.join(directory, ".minecart"))
  end

  it "reads the days a cached tree may go unused, 0 to 65535, with a default of 30" do
    {nil => 30, "" => 30, "0" => 0, "65535" => 65535}.each do |value, days|
      with_setting("SHARDS_CACHE_TREES_MAX_DAYS", value) { Shards.cache_trees_max_days.should eq(days) }
    end

    {"-1", "65536", "1.5", "week"}.each do |value|
      with_setting("SHARDS_CACHE_TREES_MAX_DAYS", value) do
        expect_raises(Shards::Error, "SHARDS_CACHE_TREES_MAX_DAYS must be a whole number of days from 0 to 65535, not #{value.inspect}") { Shards.cache_trees_max_days }
      end
    end
  end

  it "reads the megabytes the cached trees may take, 0 to 4294967295, with a default of 5000" do
    {nil => 5_000_000_000_u64, "" => 5_000_000_000_u64, "0" => 0_u64, "4294967295" => 4_294_967_295_000_000_u64}.each do |value, bytes|
      with_setting("SHARDS_CACHE_TREES_MAX_MB", value) { Shards.cache_trees_max_bytes.should eq(bytes) }
    end

    {"-1", "4294967296", "1.5", "5GB"}.each do |value|
      with_setting("SHARDS_CACHE_TREES_MAX_MB", value) do
        expect_raises(Shards::Error, "SHARDS_CACHE_TREES_MAX_MB must be a whole number of megabytes from 0 to 4294967295, not #{value.inspect}") { Shards.cache_trees_max_bytes }
      end
    end
  end
end

describe Shards do
  describe ".explicit_cache_path?" do
    it "reads the current setting" do
      with_setting("SHARDS_CACHE_PATH", "configured") { Shards.explicit_cache_path?.should be_true }
    end

    context "at the boundary of an explicit choice" do
      it "recognizes an empty but present setting" do
        with_setting("SHARDS_CACHE_PATH", "") { Shards.explicit_cache_path?.should be_true }
      end
    end

    context "just past the boundary of a choice" do
      it "reserves volume selection for an unset setting" do
        with_setting("SHARDS_CACHE_PATH", nil) { Shards.explicit_cache_path?.should be_false }
      end
    end
  end

  describe ".cache_path=" do
    it "overrides both the mirror and extracted tree" do
      Shards.with_test_volume do
        path = File.join(tmp_path, "cache")
        Dir.mkdir_p(path)
        Shards.cache_path = path
        Shards.explicit_cache_path?.should be_true
        Shards.cache_path.should eq(path)
        Shards.existing_cache_path.should eq(path)
      end
    end

    context "at the boundary of an environment change" do
      it "gives the configured path priority" do
        Shards.with_test_volume do
          Shards.cache_path = tmp_path
          ENV["SHARDS_CACHE_PATH"] = "elsewhere"
          Shards.cache_path.should eq(tmp_path)
        end
      end
    end

    context "just past the boundary of a configured run" do
      it "leaves the next unconfigured run with no explicit cache" do
        Shards.with_test_volume { Shards.explicit_cache_path?.should be_false }
      end
    end
  end

  describe ".cache_path" do
    it "uses a newly selected mirror even after an earlier lookup" do
      Shards.with_test_volume do
        Shards.cache_path
        replacement = File.join(tmp_path, "replacement")
        Dir.mkdir_p(replacement)
        ENV["SHARDS_CACHE_PATH"] = replacement
        Shards.cache_path.should eq(replacement)
      end
    end

    context "at the boundary of an existing cache" do
      it "accepts an empty directory" do
        with_setting("SHARDS_CACHE_PATH", tmp_path) { Shards.cache_path.should eq(tmp_path) }
      end
    end

    context "just past the boundary before creation" do
      it "keeps inspection separate from creation" do
        location = File.join(tmp_path, "before")
        with_setting("SHARDS_CACHE_PATH", location) do
          Shards.existing_cache_path.should be_nil
          File.exists?(location).should be_false
          Shards.cache_path.should eq(location)
          Shards.existing_cache_path.should eq(location)
        end
      end
    end
  end

  describe ".existing_cache_path" do
    it "uses a newly selected mirror even after an earlier lookup" do
      Shards.with_test_volume do
        Shards.existing_cache_path
        replacement = File.join(tmp_path, "replacement")
        Dir.mkdir_p(replacement)
        ENV["SHARDS_CACHE_PATH"] = replacement
        Shards.existing_cache_path.should eq(replacement)
      end
    end

    context "at the boundary of an existing cache" do
      it "accepts an empty directory" do
        with_setting("SHARDS_CACHE_PATH", tmp_path) { Shards.existing_cache_path.should eq(tmp_path) }
      end
    end

    context "just past the boundary before creation" do
      it "keeps inspection separate from creation" do
        location = File.join(tmp_path, "before")
        with_setting("SHARDS_CACHE_PATH", location) do
          Shards.existing_cache_path.should be_nil
          File.exists?(location).should be_false
          Shards.cache_path.should eq(location)
          Shards.existing_cache_path.should eq(location)
        end
      end
    end
  end
end
