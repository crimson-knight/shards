require "./spec_helper"

# The install directory's entries other than the state files Minecart keeps
# there (`.shards.info`, and `.shards.stats` once an install recorded stats).
private def installed_dependencies
  Dir.children(install_path).reject! { |entry| {".shards.info", Shards::INSTALLED_COPY_STATS_FILENAME}.includes?(entry) }
end

describe "prune" do
  before_each do
    metadata = {
      dependencies:             {web: "*", orm: {git: git_url(:orm), branch: "master"}},
      development_dependencies: {mock: "*"},
    }
    with_shard(metadata) { run "shards install" }

    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) { run "shards update" }
  end

  it "removes unused dependencies" do
    Dir.cd(application_path) { run "shards prune" }
    installed_dependencies.should eq(["web"])
    Shards::Info.new(install_path).installed.keys.should eq(["web"])
  end

  {% unless flag?(:win32) %}
    it "drops the stat records of the dependencies it removes" do
      # The install that writes a copy records no stats; the next one does.
      metadata = {dependencies: {web: "*", orm: {git: git_url(:orm), branch: "master"}}}
      with_shard(metadata) { 2.times { run "shards install" } }
      with_shard({dependencies: {web: "*"}}) { run "shards update" }

      stats_path = install_path(Shards::INSTALLED_COPY_STATS_FILENAME)
      File.read(stats_path).should contain(%("orm"))

      Dir.cd(application_path) { run "shards prune" }

      File.read(stats_path).should_not contain(%("orm"))
      File.read(stats_path).should contain(%("web"))
    end
  {% end %}

  it "removes directories" do
    Dir.mkdir(install_path("test"))
    Dir.cd(application_path) { run "shards prune" }
    installed_dependencies.should eq(["web"])
  end

  it "won't remove files" do
    File.write(install_path(".keep_hidden"), "")
    File.write(install_path("keep_not_hidden"), "")
    Dir.cd(application_path) { run "shards prune" }
    installed_dependencies.sort.should eq([".keep_hidden", "keep_not_hidden", "web"])
  end

  it "should not fail if the install directory does not exist" do
    FileUtils.rm_rf(install_path)
    Dir.cd(application_path) { run "shards prune" }
  end
end
