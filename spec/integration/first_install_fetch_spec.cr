require "./spec_helper"

private def cache_of(shard : String) : String
  Shards::GitResolver.new(shard, git_url(shard)).local_path
end

private def cached_git(command : String, shard : String) : String
  run("git -C #{Process.quote(cache_of(shard))} #{command}").strip
end

private def cached_commits(shard : String) : Array(String)
  cached_git("cat-file --batch-all-objects --batch-check=#{Process.quote("%(objecttype) %(objectname)")}", shard)
    .lines.compact_map(&.lchop?("commit ")).sort!
end

# Holds the lock of the library's cache until the file is closed.
private def held_cache(shard : String) : File
  Dir.mkdir_p(File.dirname(cache_of(shard)))
  held = File.new("#{cache_of(shard)}.lock", "a")
  held.flock_exclusive
  held
end

# Returns when every install has said that it waits for the library's cache, and
# fails the example when one has not after a minute.
private def wait_until_each_waits_for(shard : String, list_of_outputs : Indexable(String)) : Nil
  240.times do
    return if list_of_outputs.all? { |path| File.read(path).includes?("I: Waiting for another Minecart that is fetching #{shard}\n") }
    sleep 250.milliseconds
  end
  fail list_of_outputs.map { |path| File.read(path) }.join("\n---\n")
end

private record Run, output : String, list_of_transfers : Array(String) do
  # The refspecs that brought a whole commit into the cache.
  def content_fetches : Array(String)
    list_of_transfers.select { |line| line.includes?("git fetch") && !line.includes?("--filter") }
  end

  def fallbacks : Array(String)
    output.lines.select(&.includes?("full mirror"))
  end
end

private def minecart(command : String, env : Hash(String, String) = {} of String => String) : Run
  trace = File.expand_path("git.trace")
  File.write(trace, "")
  output = run "minecart #{command} --no-color", env: env.merge({"GIT_TRACE" => trace})
  transfers = File.read(trace).lines.select do |line|
    /built-in: git (-c \S+ )?(clone|fetch|ls-remote) /.matches?(line) && !line.includes?("--get-url")
  end
  Run.new(output, transfers)
end

# Git's first protocol serves only what the server lists: neither a commit
# behind a tip nor a single file.
private REFUSING_SERVER = {
  "GIT_CONFIG_COUNT"   => "1",
  "GIT_CONFIG_KEY_0"   => "protocol.version",
  "GIT_CONFIG_VALUE_0" => "0",
}

describe "minecart without a lock", tags: %w[git] do
  it "fetches only the chosen commit of a release, and names the library" do
    with_shard({dependencies: {web: "~> 1.1"}}) do
      result = minecart "install"
      result.output.should contain("I: Fetching #{git_url(:web)}\n")
      result.output.should contain("I: Fetching web tag v1.2.0\n")
      result.list_of_transfers.count(&.includes?("ls-remote")).should eq(1)
      result.content_fetches.size.should eq(1)
      # The listing, the candidates' commits, their shard.yml files, the commit.
      result.list_of_transfers.size.should eq(4)
      result.fallbacks.should be_empty
      cached_commits("web").should eq([git_commits(:web)[2]])
      assert_installed "web", "1.2.0"
      assert_locked "web", "1.2.0"

      Shards::Helpers.rm_rf(install_path)
      File.delete("shard.lock")
      again = minecart "install"
      again.content_fetches.should be_empty
      assert_installed "web", "1.2.0"
    end
  end

  it "never lets Git ask for a password" do
    with_shard({dependencies: {web: "~> 1.1"}}) do
      minecart("install -v").output.should contain("git -c core.askPass=true ls-remote ")
      cached_git("config core.askPass", "web").should eq("true")
    end
  end

  # Git stops with "bad revision" when it offers a commit without its files.
  it "reads the shard.yml files alone from a server that can leave files out" do
    create_git_repository "sparing", "0.1.0", "0.2.0"
    Dir.cd(git_path(:sparing)) { run "git config uploadpack.allowFilter true" }
    with_shard({dependencies: {sparing: "*"}}) do
      packets = File.expand_path("packets.trace")
      result = minecart "install", {"GIT_TRACE_PACKET" => packets}
      result.fallbacks.should be_empty
      result.list_of_transfers.size.should eq(4)
      File.read(packets).should contain("fetch> filter blob:none")
      File.read(packets).should_not contain("fetch> have ")
      cached_commits("sparing").should eq([git_commits(:sparing).first])
      assert_installed "sparing", "0.2.0"
    end
  end

  it "asks for no file when no candidate has a shard.yml" do
    create_git_repository "plain"
    create_git_release "plain", "0.1.0", false
    create_git_release "plain", "0.2.0", false
    with_shard({dependencies: {plain: "*"}}) do
      # The listing, the candidates' commits, the chosen commit.
      minecart("install").list_of_transfers.size.should eq(3)
      assert_installed "plain", "0.2.0"
    end
  end

  it "fetches a whole commit id without listing the server" do
    chosen = git_commits(:web)[3]
    with_shard({dependencies: {web: {git: git_url(:web), commit: chosen}}}) do
      result = minecart "install"
      result.list_of_transfers.size.should eq(1)
      result.output.should contain("I: Fetching #{git_url(:web)}\n")
      cached_commits("web").should eq([chosen])
      assert_installed "web", "1.1.2", git: chosen
    end
  end

  it "fetches one commit for a branch, a tag and the default branch, and repeats it with --local" do
    create_git_repository "tipped"
    create_git_version_commit "tipped", "0.1.0"
    create_git_version_commit "tipped", "0.2.0"
    chosen = git_commits(:web)[5]
    dependencies = {
      pg:     {git: git_url(:pg), branch: "master"},
      web:    {git: git_url(:web), tag: "v1.1.0"},
      tipped: {git: git_url(:tipped)},
    }
    with_shard({dependencies: dependencies}) do
      result = minecart "install"
      result.output.should contain("I: Fetching pg branch master\n")
      result.output.should contain("I: Fetching web tag v1.1.0\n")
      result.output.should contain("I: Fetching tipped HEAD\n")
      result.content_fetches.size.should eq(3)
      cached_commits("pg").should eq([git_commits(:pg).first])
      cached_commits("web").should eq([chosen])
      cached_commits("tipped").should eq([git_commits(:tipped).first])
      # Its own ref keeps a locked commit after the branch moves on.
      cached_git("for-each-ref refs/minecart", "pg").should contain("refs/minecart/#{git_commits(:pg).first}")
      lock = File.read("shard.lock")

      File.delete("shard.lock")
      Shards::Helpers.rm_rf(install_path)
      minecart("install --local").list_of_transfers.should be_empty
      File.read("shard.lock").should eq(lock)
    end
  end

  it "applies shard.override.yml and fetches transitive libraries the same way" do
    override = {dependencies: {awesome: {git: git_url(:forked_awesome), branch: "feature/super"}}}
    with_shard({dependencies: {awesome: "*"}}, nil, override) do
      minecart "install"
      cached_commits("forked_awesome").should eq([git_commits(:forked_awesome, "feature/super").first])
      cached_commits("d").size.should eq(1)
      Dir.exists?(cache_of("awesome")).should be_false
      assert_locked "d"
    end
  end

  {"install", "update", "lock"}.each do |command|
    it "writes the same lock on #{command} as from a full mirror" do
      manifest = {dependencies: {
        web: "*", orm: "*", noshardyml: "*", c: "*", inprogress: "*",
        awesome: {git: git_url(:awesome), branch: "master"},
      }}
      with_shard(manifest) do
        minecart command
        cached_git("rev-parse --is-shallow-repository", "web").should eq("true") unless command == "lock"
        small = File.read("shard.lock")

        File.delete("shard.lock")
        Shards::Helpers.rm_rf(install_path)
        Shards::Helpers.rm_rf(".shards")
        list_of_sources = %w[web orm noshardyml c d inprogress awesome].map { |shard| {shard, git_url(shard)} }
        # orm names pg by its path.
        list_of_sources << {"pg", git_path("pg")}
        list_of_sources.each do |shard, source|
          mirror = Shards::GitResolver.new(shard, source).local_path
          run "git clone --quiet --mirror -- #{Process.quote(source)} #{Process.quote(mirror)}"
        end
        result = minecart command
        result.list_of_transfers.reject(&.includes?("fetch --all")).should be_empty
        result.output.should contain("I: Fetching #{git_url(:web)}\n")
        File.read("shard.lock").should eq(small)
      end
    end
  end

  it "fetches a release tag again after the server moved it" do
    create_git_repository "retagged", "0.1.0"
    with_shard({dependencies: {retagged: "*"}}) do
      minecart "install"
      before = git_commits(:retagged).first
      create_file "retagged", "src/added.cr", "# added"
      create_git_commit "retagged", "moved"
      Dir.cd(git_path(:retagged)) { run "git tag --no-sign --force v0.1.0" }
      File.delete("shard.lock")
      Shards::Helpers.rm_rf(install_path)

      minecart("install").content_fetches.size.should eq(1)
      cached_git("rev-parse v0.1.0", "retagged").should_not eq(before)
      File.exists?(install_path("retagged", "src", "added.cr")).should be_true
    end
  end

  it "warns once and uses a full mirror when the server refuses a commit" do
    create_git_repository "strict"
    create_git_version_commit "strict", "0.1.0"
    create_git_version_commit "strict", "0.2.0"
    chosen = git_commits(:strict)[1]
    with_shard({dependencies: {strict: {git: git_url(:strict), commit: chosen}}}) do
      result = minecart "install", REFUSING_SERVER
      result.fallbacks.should eq(["W: Could not fetch only the chosen commit for strict from localhost. Falling back to a full mirror."])
      cached_git("config remote.origin.mirror", "strict").should eq("true")
      cached_commits("strict").size.should eq(git_commits(:strict).size)
      assert_installed "strict", "0.1.0", git: chosen
    end
  end

  it "warns once and uses a full mirror when the server refuses the shard.yml files" do
    create_git_repository "filtering", "0.1.0", "0.2.0"
    Dir.cd(git_path(:filtering)) { run "git config uploadpack.allowFilter true" }
    with_shard({dependencies: {filtering: "*"}}) do
      result = minecart "install", REFUSING_SERVER
      result.fallbacks.should eq(["W: Could not fetch only the chosen commit for filtering from localhost. Falling back to a full mirror."])
      cached_git("config remote.origin.mirror", "filtering").should eq("true")
      assert_installed "filtering", "0.2.0"
    end
  end

  it "reports an unreachable server without calling it a refusal" do
    with_shard({dependencies: {web: "*"}}) do
      ex = expect_raises(FailedCommand) { run "minecart install --no-color", env: {"GIT_ALLOW_PROTOCOL" => "https"} }
      ex.stdout.should contain("Failed to clone #{git_url(:web)}")
      ex.stdout.should_not contain("Falling back")
      Dir.exists?(cache_of("web")).should be_false
    end
  end

  # The place of web's cache is locked until both installs saw it empty and
  # wait, so that either may be the first.
  {
    "of one release"                    => {"release", "release"},
    "of 39 digits"                      => {"39 digits", "39 digits"},
    "of a release and one of 39 digits" => {"release", "39 digits"},
  }.each do |pair, list_of_kinds|
    it "gives two installs #{pair} on an empty cache the lock of an install on its own" do
      chosen = git_commits(:web)[2]
      requirements = {
        "release"   => {git: git_url(:web), version: "~> 1.1"},
        "39 digits" => {git: git_url(:web), commit: chosen[0...39]},
      }
      with_shard({name: "first"}) do
        cache = File.expand_path(".shards")
        list_of_locks = list_of_kinds.map do |kind|
          File.write("shard.yml", to_shard_yaml({dependencies: {web: requirements[kind], c: "*"}}))
          run "minecart install --no-color"
          lock = File.read("shard.lock")
          {".shards", install_path}.each { |path| Shards::Helpers.rm_rf(path) }
          File.delete("shard.lock")
          lock
        end

        held = held_cache("web")
        list_of_installs = list_of_kinds.map_with_index do |kind, index|
          project = File.expand_path("project#{index}")
          Dir.mkdir(project)
          File.write(File.join(project, "shard.yml"), to_shard_yaml({dependencies: {web: requirements[kind], c: "*"}}))
          output = File.open(File.join(project, "output"), "w")
          {project, Process.new("minecart", ["install", "--no-color"], chdir: project, output: output, error: output, env: {"SHARDS_CACHE_PATH" => cache})}
        end
        list_of_outputs = list_of_installs.map { |project, _| File.join(project, "output") }
        wait_until_each_waits_for("web", list_of_outputs)
        Dir.exists?(cache_of("web")).should be_false
        held.close

        list_of_installs.each_with_index do |(project, process), index|
          process.wait.success?.should be_true, File.read(list_of_outputs[index])
          File.read(list_of_outputs[index]).should_not contain("Falling back to a full mirror")
          File.read(File.join(project, "shard.lock")).should eq(list_of_locks[index])
        end
        complete = list_of_kinds.includes?("39 digits")
        cached_git("rev-parse --is-shallow-repository", "web").should eq((!complete).to_s)
        Dir.children(File.dirname(cache_of("web"))).select(&.starts_with?("minecart-mirror")).should be_empty
      end
    end
  end

  # Issue #41: the first is refused and makes a mirror, which the second uses.
  it "gives two installs on one shallow cache and a refusing server one mirror, one warning and the right lock" do
    create_git_repository "shared"
    {"0.1.0", "0.2.0", "0.3.0"}.each { |release| create_git_version_commit "shared", release }
    tip, *list_of_chosen = git_commits(:shared)
    with_shard({dependencies: {shared: {git: git_url(:shared), commit: tip}}}) do
      cache = File.expand_path(".shards")
      minecart "install"
      cached_commits("shared").should eq([tip])

      held = held_cache("shared")
      env = REFUSING_SERVER.merge({"SHARDS_CACHE_PATH" => cache})
      list_of_installs = list_of_chosen.map_with_index do |chosen, index|
        project = File.expand_path("project#{index}")
        Dir.mkdir(project)
        File.write(File.join(project, "shard.yml"), to_shard_yaml({dependencies: {shared: {git: git_url(:shared), commit: chosen}}}))
        output = File.open(File.join(project, "output"), "w")
        {project, chosen, Process.new("minecart", ["install", "--no-color"], chdir: project, output: output, error: output, env: env)}
      end
      list_of_outputs = list_of_installs.map { |project, _, _| File.join(project, "output") }
      wait_until_each_waits_for("shared", list_of_outputs)
      held.close

      list_of_installs.each_with_index do |(project, chosen, process), index|
        process.wait.success?.should be_true, File.read(list_of_outputs[index])
        File.read(File.join(project, "shard.lock")).should contain("+git.commit.#{chosen}")
      end
      list_of_outputs.sum { |path| File.read(path).scan("Falling back to a full mirror").size }.should eq(1)
      cached_git("config remote.origin.mirror", "shared").should eq("true")
      cached_git("rev-parse --is-shallow-repository", "shared").should eq("false")
      cached_git("fsck --no-progress", "shared")
      (list_of_chosen - cached_commits("shared")).should be_empty
      Dir.children(File.dirname(cache_of("shared"))).select(&.starts_with?("minecart-mirror")).should be_empty
    end
  end

  {"licenses", "sbom", "compliance-report"}.each do |command|
    it "fetches the locked release alone for `#{command}` on a new checkout" do
      with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
        result = minecart command
        result.content_fetches.size.should eq(1)
        result.fallbacks.should be_empty
        cached_commits("web").should eq([git_commits(:web)[2]])
      end
    end
  end

  it "fetches the locked release alone for `policy check` on a new checkout" do
    create_git_repository "licensed"
    {"1.0.0", "1.1.0"}.each { |release| create_git_release "licensed", release, {license: "MIT"} }
    with_shard({dependencies: {licensed: "*"}}, {licensed: "1.0.0"}) do
      File.write ".minecart-policy.yml", {
        version: 1,
        rules:   {security: {require_license: true, block_postinstall: true}},
      }.to_yaml
      result = minecart "policy check"
      result.output.should_not contain("warning")
      result.content_fetches.size.should eq(1)
      cached_commits("licensed").should eq([git_commits(:licensed)[1]])
    end
  end

  it "fetches the locked release alone when ai-docs are updated and the cache is gone" do
    with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
      minecart "install"
      Shards::Helpers.rm_rf(".shards")
      minecart("ai-docs update web").content_fetches.size.should eq(1)
      cached_commits("web").should eq([git_commits(:web)[2]])
    end
  end

  context "at the boundary of a whole commit id" do
    it "fetches 40 digits alone" do
      chosen = git_commits(:web).first
      with_shard({dependencies: {web: {git: git_url(:web), commit: chosen}}}) do
        minecart "install"
        cached_commits("web").should eq([chosen])
      end
    end
  end

  context "just past the boundary of a whole commit id" do
    it "uses a full mirror for 39 digits" do
      chosen = git_commits(:web).first
      with_shard({dependencies: {web: {git: git_url(:web), commit: chosen[0...39]}}}) do
        result = minecart "install"
        result.fallbacks.should be_empty
        cached_git("config remote.origin.mirror", "web").should eq("true")
        assert_installed "web", "2.1.0", git: chosen
      end
    end
  end
end
