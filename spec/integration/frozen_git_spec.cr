require "./spec_helper"

private def frozen_cache(shard : String = "web") : String
  Shards::GitResolver.new(shard, git_url(shard)).local_path
end

private def cached_git(command : String, shard : String = "web") : String
  run("git -C #{Process.quote(frozen_cache(shard))} #{command}").strip
end

# Count actual Git operations, including retries, independently of CLI progress.
private def frozen_transfers(options : String = "") : Array(String)
  trace = File.expand_path("git.trace")
  pack = File.expand_path("received.pack")
  File.write(trace, "")
  File.write(pack, "")
  run "minecart install --frozen --no-color #{options}", env: {"GIT_TRACE" => trace, "GIT_TRACE_PACKFILE" => pack}
  File.read(trace).lines.select { |line| /built-in: git (clone|fetch|ls-remote --refs) /.matches?(line) }
end

private def cached_commits(shard : String = "web") : Array(String)
  cached_git("cat-file --batch-all-objects --batch-check=#{Process.quote("%(objecttype) %(objectname)")}", shard)
    .lines.select(&.starts_with?("commit ")).sort!
end

private def seed_web_mirror : Nil
  run "git clone --quiet --mirror #{Process.quote(git_url(:web))} #{Process.quote(frozen_cache)}"
end

private WEB_ORIGIN = "https://example.invalid/team/web.git"

# Keep the checksum of the local fixture and expose its cached objects under
# the URL in both manifests. Only the child Git processes see this config.
private def with_web_origin(configured : String, effective : String, shallow : Bool, & : String, Hash(String, String) ->) : Nil
  commit = git_commits(:web).first
  with_shard({dependencies: {web: {git: git_url(:web), commit: commit}}}, {web: "2.1.0+git.commit.#{commit}"}) do
    {"shard.yml", "shard.lock"}.each do |file|
      File.write(file, File.read(file).sub(git_url(:web), WEB_ORIGIN))
    end
    path = Shards::GitResolver.new("web", WEB_ORIGIN).local_path
    mode = shallow ? "--bare --depth 1" : "--mirror"
    run "git clone --quiet #{mode} #{Process.quote(git_url(:web))} #{Process.quote(path)}"
    run "git -C #{Process.quote(path)} remote set-url origin #{Process.quote(configured)}"
    # Layer the rewrite over the runner's checkout settings. Replacing the
    # global config changes line endings on Git for Windows.
    env = {
      "GIT_CONFIG_COUNT"   => "1",
      "GIT_CONFIG_KEY_0"   => "url.#{effective}.insteadOf",
      "GIT_CONFIG_VALUE_0" => configured,
      "GIT_ALLOW_PROTOCOL" => "file",
      "GIT_TRACE"          => File.expand_path("rewrite.trace"),
    }
    run("git -C #{Process.quote(path)} ls-remote --get-url origin", env: env).strip.should eq(effective)
    yield path, env
  end
end

describe "Shards::Commands::Install", tags: %w[git] do
  describe "#run" do
    it "downloads only the locked tag and checks that ref without a warm pack" do
      create_git_repository "tagged", "0.1.0", "0.2.0", "0.3.0"
      Dir.cd(git_path(:tagged)) { run "git tag --no-sign -fa v0.2.0 -m release HEAD~1" }
      with_shard({dependencies: {tagged: "0.2.0"}}, {tagged: "0.2.0"}) do
        Dir.exists?(frozen_cache("tagged")).should be_false
        cold = frozen_transfers
        cold.size.should eq(1)
        cold.first.should contain("fetch --quiet --no-tags --depth 1 --force -- origin refs/tags/v0.2.0:refs/tags/v0.2.0")
        File.size("received.pack").should be > 0
        cached_commits("tagged").should eq(["commit #{git_commits(:tagged)[1]}"])
        cached_git("for-each-ref --format=#{Process.quote("%(refname)")}", "tagged").should eq("refs/tags/v0.2.0")
        cached_git("rev-parse --is-shallow-repository", "tagged").should eq("true")
        assert_installed "tagged", "0.2.0"

        warm = frozen_transfers
        warm.size.should eq(1)
        warm.first.should contain("ls-remote --refs -- origin refs/tags/v0.2.0")
        File.size("received.pack").should eq(0)
        Shards::Helpers.rm_rf(install_path)
        frozen_transfers("--local").should be_empty
        assert_installed "tagged", "0.2.0"
      end
    end

    it "checks only the transitive tag on a warm mixed lock" do
      parent = git_commits(:c).first
      lock = {c: "0.2.0+git.commit.#{parent}", d: "0.2.0"}
      with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
        frozen_transfers.size.should eq(2)
        cached_commits("c").should eq(["commit #{parent}"])
        cached_commits("d").should eq(["commit #{git_commits(:d).first}"])
        cached_git("for-each-ref --format=#{Process.quote("%(refname)")}", "c").should eq("refs/minecart/#{parent}")
        cached_git("for-each-ref --format=#{Process.quote("%(refname)")}", "d").should eq("refs/tags/v0.2.0")
        warm = frozen_transfers("--jobs=1")
        warm.size.should eq(1)
        warm.first.should contain("ls-remote --refs -- origin refs/tags/v0.2.0")
        File.size("received.pack").should eq(0)
        assert_installed "c", "0.2.0", git: parent
        assert_installed "d", "0.2.0"
      end
    end

    it "downloads just the locked tree for each direct and transitive commit" do
      parent = git_commits(:c).first
      child = git_commits(:d).first
      lock = {c: "0.2.0+git.commit.#{parent}", d: "0.2.0+git.commit.#{child}"}
      with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
        Dir.exists?(frozen_cache("c")).should be_false
        frozen_transfers.size.should eq(2)
        {"c" => parent, "d" => child}.each do |shard, commit|
          assert_installed shard, "0.2.0", git: commit
          cached_commits(shard).should eq(["commit #{commit}"])
          cached_git("for-each-ref refs/heads refs/remotes refs/tags", shard).should be_empty
          cached_git("rev-parse --is-shallow-repository", shard).should eq("true")
          Shards::Checksum.compute(install_path(shard)).should eq(fixture_lock_checksum(git_url(shard), "0.2.0"))
        end
      end
    end

    context "at the boundary of a cached lock" do
      it "checks out a non-tip commit again without a fetch, even with one job" do
        commit = git_commits(:web)[2]
        with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
          frozen_transfers("--jobs=1").size.should eq(1)
          Shards::Helpers.rm_rf(install_path)
          frozen_transfers("--jobs=1").should be_empty
          assert_installed "web", "1.2.0", git: commit
          cached_commits.should eq(["commit #{commit}"])
        end
      end

      it "fetches only the moved shard and retains both pins across a rollback" do
        first = git_commits(:web)[4]
        second = git_commits(:web)[2]
        pg = "0.3.0+git.commit.#{git_commits(:pg).first}"
        original = {web: "1.1.1+git.commit.#{first}", pg: pg}
        with_shard({dependencies: {web: "*", pg: "*"}}, original) do
          frozen_transfers.size.should eq(2)
          cached_commits.should eq(["commit #{first}"])
          File.write("shard.lock", to_lock_yaml({web: "1.2.0+git.commit.#{second}", pg: pg}))
          transfers = frozen_transfers
          transfers.size.should eq(1)
          transfers.first.should contain(second)
          cached_commits.should eq(["commit #{first}", "commit #{second}"].sort)
          cached_git("rev-list --all").lines.sort!.should eq([first, second].sort)
          assert_installed "web", "1.2.0", git: second
          File.write("shard.lock", to_lock_yaml(original))
          frozen_transfers.should be_empty
          assert_installed "web", "1.1.1", git: first
        end
      end
    end

    context "just past the boundary of matching content" do
      it "rejects a force-moved tag in a shallow cache before scripts run" do
        create_git_repository "moved", "0.1.0", "0.2.0"
        with_shard({dependencies: {moved: "0.1.0"}}, {moved: "0.1.0"}) do
          expected = fixture_lock_checksum(git_url(:moved), "0.1.0")
          frozen_transfers
          cached_commits("moved").should eq(["commit #{git_commits(:moved)[1]}"])
          Dir.cd(git_path(:moved)) { run "git tag --no-sign --force v0.1.0 HEAD" }
          actual = fixture_lock_checksum(git_url(:moved), "0.1.0")
          ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color" }
          ex.stdout.should contain("Checksum verification failed for moved.\n  Expected: #{expected}\n  Got:      #{actual}")
          ex.stdout.should_not contain("Falling back")
          cached_git("rev-parse v0.1.0", "moved").should eq(git_commits(:moved).first)
          cached_git("tag --list --column=never", "moved").should eq("v0.1.0")
          Shards::Checksum.compute(install_path("moved")).should eq(expected)
        end
      end

      it "rejects an edited installed file even when the pinned object is cached" do
        commit = git_commits(:web)[2]
        with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
          frozen_transfers
          File.write(install_path("web", "src", "web.cr"), "edited")
          ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color" }
          ex.stdout.should contain("Checksum verification failed for web: the installed copy in #{install_path("web")} no longer matches its locked source.")
          ex.stdout.should contain("No dependency scripts were run.")
        end
      end

      it "rejects a wrong sha256-v2 digest on the very first checkout" do
        commit = git_commits(:web)[2]
        version = "1.2.0+git.commit.#{commit}"
        with_shard({dependencies: {web: "*"}}, {web: version}) do
          wrong = "sha256-v2:#{"0" * 64}"
          File.write("shard.lock", File.read("shard.lock").sub(/sha256-v2:[a-f0-9]+/, wrong))
          ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color" }
          ex.stdout.should contain("Checksum verification failed for web.\n  Expected: #{wrong}\n  Got:      #{fixture_lock_checksum(git_url(:web), version)}")
        end
      end
    end
  end

  it "stores a dash-prefixed Git URL as the origin value after the option terminator" do
    url = "-fixture:web.git"
    commit = git_commits(:web).first
    with_shard({dependencies: {web: "*"}}, {web: "2.1.0+git.commit.#{commit}"}) do
      {"shard.yml", "shard.lock"}.each do |file|
        File.write(file, File.read(file).sub(git_url(:web), url))
      end
      trace = File.expand_path("origin.trace")
      env = {
        "GIT_CONFIG_COUNT"   => "1",
        "GIT_CONFIG_KEY_0"   => "url.#{git_url(:web)}.insteadOf",
        "GIT_CONFIG_VALUE_0" => url,
        "GIT_ALLOW_PROTOCOL" => "file",
        "GIT_TRACE"          => trace,
      }
      run "minecart install --frozen --no-color", env: env
      path = Shards::GitResolver.new("web", url).local_path
      run("git -C #{Process.quote(path)} config --get remote.origin.url").strip.should eq(url)
      File.read(trace).should contain("built-in: git config -- remote.origin.url #{url}")
      assert_installed "web", "2.1.0", git: commit
    end
  end

  it "keeps a shallow release usable offline if both the tag check and mirror clone fail" do
    with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
      frozen_transfers.size.should eq(1)
      commit = git_commits(:web)[2]
      cached_git("rev-parse --is-shallow-repository").should eq("true")
      cached_commits.should eq(["commit #{commit}"])
      parent = File.dirname(frozen_cache)
      siblings = Dir.children(parent).sort!
      trace = File.expand_path("failed-mirror.trace")
      env = {"GIT_ALLOW_PROTOCOL" => "https", "GIT_TRACE" => trace}
      ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color", env: env }
      ex.stdout.lines.select(&.includes?("Falling back")).should eq(["W: Could not fetch the locked commit for web from localhost. Falling back to a full mirror."])
      ex.stdout.should contain("Failed to clone #{git_url(:web)}")
      File.read(trace).should contain("built-in: git clone")
      Dir.children(parent).sort!.should eq(siblings)
      cached_git("rev-parse --is-shallow-repository").should eq("true")
      cached_git("rev-parse v1.2.0").should eq(commit)
      cached_commits.should eq(["commit #{commit}"])
      Shards::Helpers.rm_rf(install_path)
      frozen_transfers("--local").should be_empty
      assert_installed "web", "1.2.0"
    end
  end

  it "leaves no cache when the first fetch and the mirror both fail, and --local names the library" do
    with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
      env = {"GIT_ALLOW_PROTOCOL" => "https"}
      ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color", env: env }
      ex.stdout.should contain("Failed to clone #{git_url(:web)}")
      Dir.exists?(frozen_cache).should be_false

      File.delete("shard.lock")
      ex = expect_raises(FailedCommand) { run "minecart install --local --no-color" }
      ex.stdout.lines.should contain(%(E: Missing repository cache for "web". Please run without --local to fetch it.))
      Dir.exists?(frozen_cache).should be_false
    end
  end

  it "warns once and clones a mirror when the server refuses a single commit" do
    commit = git_commits(:web)[2]
    with_shard({dependencies: {web: "*"}}, {web: "1.1.1+git.commit.#{git_commits(:web)[4]}"}) do
      frozen_transfers
      # Refuse the fetch at the upload-pack boundary. The fresh mirror
      # negotiates with the original repository's normal upload-pack.
      cached_git("config remote.origin.uploadpack false")
      File.write("shard.lock", to_lock_yaml({web: "1.2.0+git.commit.#{commit}"}))
      output = run "minecart install --frozen --no-color"
      output.lines.select(&.includes?("Falling back")).should eq(["W: Could not fetch the locked commit for web from localhost. Falling back to a full mirror."])
      cached_git("config remote.origin.mirror").should eq("true")
      cached_commits.size.should eq(git_commits(:web).size)
      assert_installed "web", "1.2.0", git: commit
      frozen_transfers.should be_empty
    end
  end

  it "warns once and replaces a shallow cache when the host refuses a tag" do
    with_shard({dependencies: {web: "*"}}, {web: "1.1.1"}) do
      frozen_transfers
      cached_git("rev-parse --is-shallow-repository").should eq("true")
      cached_git("config remote.origin.uploadpack false")
      File.write("shard.lock", to_lock_yaml({web: "1.2.0"}))
      output = run "minecart install --frozen --no-color"
      output.lines.select(&.includes?("Falling back")).should eq(["W: Could not fetch the locked commit for web from localhost. Falling back to a full mirror."])
      cached_git("config remote.origin.mirror").should eq("true")
      cached_commits.size.should eq(git_commits(:web).size)
      assert_installed "web", "1.2.0"
      frozen_transfers("--local").should be_empty
    end
  end

  it "refreshes an existing full mirror in place when the host refuses a missing commit" do
    create_git_repository "mirror", "0.1.0"
    with_shard({dependencies: {mirror: "*"}}) do
      path = frozen_cache("mirror")
      run "git clone --quiet --mirror #{Process.quote(git_url(:mirror))} #{Process.quote(path)}"
      cached_git("rev-parse --is-shallow-repository", "mirror").should eq("false")
      cached_commits("mirror").size.should eq(1)
      create_git_release "mirror", "0.2.0"
      commit = git_commits(:mirror).first
      File.write("shard.lock", to_lock_yaml({mirror: "0.2.0+git.commit.#{commit}"}))
      # Git invokes this upload-pack through its shell. Refuse just the first
      # request and let the subsequent full fetch reach the fixture.
      upload = "if test ! -e tried; then touch tried; exit 1; fi; git upload-pack"
      cached_git("config remote.origin.uploadpack #{Process.quote(upload)}", "mirror")
      trace = File.expand_path("refusal.trace")
      output = run "minecart install --frozen --no-color", env: {"GIT_TRACE" => trace}
      output.lines.select(&.includes?("Falling back")).should eq(["W: Could not fetch the locked commit for mirror from localhost. Falling back to a full mirror."])
      transfers = File.read(trace).lines.select { |line| /built-in: git (clone|fetch) /.matches?(line) }
      transfers.size.should eq(2)
      # A complete mirror asks for the commit with its history (#48).
      transfers.first.should contain("fetch --quiet --no-tags -- origin #{commit}:refs/minecart/#{commit}")
      transfers.last.should contain("fetch --all --quiet --force")
      File.exists?(File.join(path, "tried")).should be_true
      cached_git("rev-parse --is-shallow-repository", "mirror").should eq("false")
      cached_git("rev-parse v0.2.0", "mirror").should eq(commit)
      cached_commits("mirror").size.should eq(2)
      assert_installed "mirror", "0.2.0", git: commit
      frozen_transfers.should be_empty
    end
  end

  it "reuses a hand-seeded full mirror with both URLs intact" do
    commit = git_commits(:web)[2]
    with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
      seed_web_mirror
      frozen_transfers.should be_empty
      assert_installed "web", "1.2.0", git: commit
      cached_git("rev-parse --is-shallow-repository").should eq("false")
      cached_git("rev-parse v1.2.0").should eq(commit)
    end
  end

  {"git@example.invalid:team/web.git", "https://reader:fixture@example.invalid/team/web.git"}.each do |rewrite|
    {true, false}.each do |shallow|
      it "reuses a warm cache online and offline with #{rewrite} (shallow #{shallow})" do
        with_web_origin(WEB_ORIGIN, rewrite, shallow) do |path, env|
          {"", "--local"}.each do |option|
            run "minecart install --frozen --no-color #{option}", env: env
            assert_installed "web", "2.1.0", git: git_commits(:web).first
            run("git -C #{Process.quote(path)} rev-parse --is-shallow-repository").strip.should eq(shallow.to_s)
            Shards::Helpers.rm_rf(install_path)
          end
          File.read("rewrite.trace").lines.select { |line| /built-in: git (fetch|clone) /.matches?(line) }.should be_empty
        end
      end
    end
  end

  it "accepts a same-repository SSH origin rewritten back to HTTPS" do
    with_web_origin("git@example.invalid:team/web.git", WEB_ORIGIN, true) do |_, env|
      run "minecart install --frozen --local --no-color", env: env
      assert_installed "web", "2.1.0", git: git_commits(:web).first
    end
  end

  {"https://other.invalid/team/web.git", "https://example.invalid/team/other.git", "file:///team/web.git"}.each do |other|
    {true, false}.each do |configured|
      it "refuses another repository #{other} offline (configured #{configured})" do
        original, effective = configured ? {other, WEB_ORIGIN} : {WEB_ORIGIN, other}
        with_web_origin(original, effective, false) do |path, env|
          ex = expect_raises(FailedCommand) { run "minecart install --frozen --local --no-color", env: env }
          ex.stdout.should contain(%(Missing repository cache for "web". Please run without --local to fetch it.))
          Dir.exists?(path).should be_true
          refute_installed "web"
        end
      end
    end
  end

  {"configured", "effective", "missing"}.each do |change|
    it "refuses a seeded mirror offline on origin mismatch (#{change})" do
      commit = git_commits(:web)[2]
      with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
        seed_web_mirror
        original = Process.quote(git_url(:web))
        other = Process.quote(git_url(:pg))
        case change
        when "configured"
          cached_git("remote set-url origin #{other}")
          cached_git("config url.#{original}.insteadOf #{other}")
          cached_git("ls-remote --get-url origin").should eq(git_url(:web))
        when "effective"
          cached_git("config url.#{other}.insteadOf #{original}")
          cached_git("config remote.origin.url").should eq(git_url(:web))
        when "missing"
          cached_git("config --unset remote.origin.url")
        end
        ex = expect_raises(FailedCommand) { run "minecart install --frozen --local --no-color" }
        ex.stdout.should contain(%(Missing repository cache for "web". Please run without --local to fetch it.))
        refute_installed "web"
      end
    end
  end

  {"update", "install"}.each do |command|
    it "adds only the newly chosen commit on #{command} after a frozen install" do
      commit = git_commits(:web)[2]
      with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
        frozen_transfers
        cached_commits.should eq(["commit #{commit}"])
        File.delete("shard.lock") if command == "install"
        run "minecart #{command} --no-color"
        cached_git("rev-parse --is-shallow-repository").should eq("true")
        cached_commits.should eq(["commit #{commit}", "commit #{git_commits(:web).first}"].sort)
        assert_installed "web", "2.1.0"
      end
    end
  end

  it "keeps the full mirror path for abbreviated commit IDs" do
    short = git_commits(:web)[2][0...39]
    version = "1.2.0+git.commit.#{short}"
    with_shard({dependencies: {web: "*"}}, {web: version}) do
      frozen_transfers.size.should eq(1)
      cached_git("config remote.origin.mirror").should eq("true")
      cached_git("rev-parse v1.2.0").should eq(git_commits(:web)[2])
      assert_installed "web", version
    end
  end

  it "leaves an overlong commit ID to the existing locked-version error" do
    version = "1.2.0+git.commit.0#{git_commits(:web)[2]}"
    with_shard({dependencies: {web: "*"}}, {web: version}) do
      ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color" }
      ex.stdout.should contain("Locked version #{version} for web was not found in git: #{git_url(:web)}")
      ex.stdout.should_not contain("Falling back")
    end
  end
end
