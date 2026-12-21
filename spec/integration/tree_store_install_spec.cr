require "./spec_helper"

private def store_trees(cache : String) : Array(String)
  trees = File.join(cache, "minecart-trees", "trees")
  Dir.exists?(trees) ? Dir.children(trees).sort! : [] of String
end

private def store_staging(cache : String) : Array(String)
  staging = File.join(cache, "minecart-trees", "staging")
  Dir.exists?(staging) ? Dir.children(staging) : [] of String
end

private def tree_id_of(shard : String, version : String) : String
  run("git -C #{Process.quote(git_path(shard))} rev-parse #{Process.quote("v#{version}^{tree}")}").strip
end

# Starts `minecart install` in *directory* with the shared *cache* and returns
# the running process with its combined output.
private def start_install(directory : String, cache : String) : {Process, IO::Memory}
  output = IO::Memory.new
  process = Process.new("minecart", ["install", "--no-color"],
    env: {"CRYSTAL_PATH" => Shards::Specs.crystal_path, "SHARDS_CACHE_PATH" => cache},
    chdir: directory, output: output, error: output)
  {process, output}
end

describe "Shards::Commands::Install", tags: %w[git] do
  describe "with the tree store" do
    it "stores each reused tree once under its Git tree id" do
      metadata = {dependencies: {web: "*", orm: "*"}}
      with_shard(metadata) do
        run "minecart install --no-color"
        run "minecart install --no-color"

        cache = File.expand_path(".shards")
        store_trees(cache).should eq([tree_id_of("orm", "0.5.0"), tree_id_of("pg", "0.2.1"), tree_id_of("web", "2.1.0")].sort)
        store_staging(cache).should be_empty
        Shards::Checksum.compute(File.join(cache, "minecart-trees", "trees", tree_id_of("web", "2.1.0"), "files"))
          .should eq(Shards::Checksum.compute(install_path("web")))
      end
    end

    it "reuses the stored tree on the next install instead of extracting it again" do
      metadata = {dependencies: {web: "*"}}
      with_shard(metadata) do
        run "minecart install --no-color"
        run "minecart install --no-color"
        cache = File.expand_path(".shards")
        stored = File.join(cache, "minecart-trees", "trees", tree_id_of("web", "2.1.0"), "files", "shard.yml")
        stat_before = File.info(stored)

        run "minecart install --no-color"

        File.info(stored).same_file?(stat_before).should be_true
        File.info(stored).modification_time.should eq(stat_before.modification_time)
      end
    end

    it "installs each dependency from the store on a cold install, and edits to it stay in lib" do
      metadata = {dependencies: {web: "*", orm: "*"}}
      with_shard(metadata) do
        run "minecart install --no-color"

        cache = File.expand_path(".shards")
        store_trees(cache).should eq([tree_id_of("orm", "0.5.0"), tree_id_of("pg", "0.2.1"), tree_id_of("web", "2.1.0")].sort)
        stored = File.join(cache, "minecart-trees", "trees", tree_id_of("web", "2.1.0"), "files")
        installed_shard_yml = install_path("web", "shard.yml")
        File.read(installed_shard_yml).should eq(File.read(File.join(stored, "shard.yml")))
        stored_digest = Shards::Checksum.compute(stored)

        File.open(installed_shard_yml, "a", &.print("# edited in lib\n"))

        Shards::Checksum.compute(stored).should eq(stored_digest)
        File.read(File.join(stored, "shard.yml")).should_not contain("edited in lib")
      end
    end

    it "lets two installs that share a cache fill an empty store at the same time" do
      metadata = {dependencies: {web: "*", orm: "*"}}
      cache = File.join(tmp_path, "shared-store-cache")
      Shards::Helpers.rm_rf(cache)
      list_of_projects = {"first", "second"}.map do |label|
        directory = File.join(tmp_path, "shared-store-#{label}")
        Shards::Helpers.rm_rf(directory)
        Dir.mkdir_p(directory)
        File.write(File.join(directory, "shard.yml"), to_shard_yaml(metadata))
        process, output = start_install(directory, cache)
        fail "install failed: #{output}" unless process.wait.success?
        directory
      end
      # Both projects are installed and locked; each next install verifies
      # its reused copies against the store, which both now fill at once.
      Shards::Helpers.rm_rf(File.join(cache, "minecart-trees"))

      list_of_runs = list_of_projects.map { |directory| start_install(directory, cache) }
      list_of_runs.each do |process, output|
        status = process.wait
        fail "install failed: #{output}" unless status.success?
      end

      store_trees(cache).should eq([tree_id_of("orm", "0.5.0"), tree_id_of("pg", "0.2.1"), tree_id_of("web", "2.1.0")].sort)
      store_staging(cache).should be_empty
      first, second = list_of_projects
      %w[web orm pg].each do |name|
        Shards::Checksum.compute(File.join(first, "lib", name)).should eq(Shards::Checksum.compute(File.join(second, "lib", name)))
      end
      File.read(File.join(first, "shard.lock")).should eq(File.read(File.join(second, "shard.lock")))
    end
  end
end
