require "./spec_helper"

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
