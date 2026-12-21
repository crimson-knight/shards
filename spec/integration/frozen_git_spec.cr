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
  File.write(trace, "")
  run "minecart install --frozen --no-color #{options}", env: {"GIT_TRACE" => trace}
  File.read(trace).lines.select { |line| /built-in: git (clone|fetch) /.matches?(line) }
end

private def cached_commits(shard : String = "web") : Array(String)
  cached_git("cat-file --batch-all-objects --batch-check=#{Process.quote("%(objecttype) %(objectname)")}", shard)
    .lines.select(&.starts_with?("commit ")).sort!
end

private def seed_web_mirror : Nil
  run "git clone --quiet --mirror #{Process.quote(git_url(:web))} #{Process.quote(frozen_cache)}"
end

describe "Shards::Commands::Install", tags: %w[git] do
  describe "#run" do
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
    it "resolves versions with a full mirror on #{command} after a frozen install" do
      commit = git_commits(:web)[2]
      with_shard({dependencies: {web: "*"}}, {web: "1.2.0+git.commit.#{commit}"}) do
        frozen_transfers
        cached_commits.should eq(["commit #{commit}"])
        File.delete("shard.lock") if command == "install"
        run "minecart #{command} --no-color"
        cached_git("config remote.origin.mirror").should eq("true")
        cached_git("rev-parse --is-shallow-repository").should eq("false")
        cached_commits.size.should eq(git_commits(:web).size)
        assert_installed "web", "2.1.0"
      end
    end
  end

  it "keeps the full mirror path for tags and abbreviated commit IDs" do
    short = git_commits(:web)[2][0...39]
    {"1.2.0", "1.2.0+git.commit.#{short}"}.each do |version|
      with_shard({dependencies: {web: "*"}}, {web: version}) do
        frozen_transfers.size.should eq(1)
        cached_git("config remote.origin.mirror").should eq("true")
        cached_git("rev-parse v1.2.0").should eq(git_commits(:web)[2])
        assert_installed "web", version
      end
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
