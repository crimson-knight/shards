require "./spec_helper"

private def cache_of(shard : String) : String
  Shards::GitResolver.new(shard, git_url(shard)).local_path
end

private def cached_git(command : String, shard : String) : String
  run("git -C #{Process.quote(cache_of(shard))} #{command}").strip
end

private def cached_commits(shard : String) : Array(String)
  cached_git("cat-file --batch-all-objects --batch-check=#{Process.quote("%(objecttype) %(objectname)")}", shard)
    .lines.select(&.starts_with?("commit ")).sort!
end

# Runs a plain `minecart install` and returns the Git operations that reach a
# remote (clone, fetch, ls-remote), read from a Git trace of the child processes.
private def install_transfers(options : String = "") : Array(String)
  trace = File.expand_path("git.trace")
  pack = File.expand_path("received.pack")
  File.write(trace, "")
  File.write(pack, "")
  run "minecart install --no-color #{options}", env: {"GIT_TRACE" => trace, "GIT_TRACE_PACKFILE" => pack}
  File.read(trace).lines.select { |line| /built-in: git (clone|fetch|ls-remote --refs|ls-remote --) /.matches?(line) }
end

# The server listed its refs, and only single commits were fetched.
private def chosen_fetch?(list_of_transfers : Array(String)) : Bool
  list_of_transfers.any?(&.includes?("ls-remote --")) && list_of_transfers.none?(&.includes?("clone"))
end

private def locked_fetch?(list_of_transfers : Array(String)) : Bool
  !list_of_transfers.empty? && list_of_transfers.all? { |line| line.includes?("--depth 1") || line.includes?("ls-remote --refs") }
end

describe "Shards::Commands::Install", tags: %w[git] do
  describe "#run without --frozen" do
    context "when shard.lock satisfies shard.yml" do
      it "fetches only each locked commit and tag on a cold cache" do
        parent = git_commits(:c).first
        lock = {c: "0.2.0+git.commit.#{parent}", d: "0.2.0"}
        with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
          Dir.exists?(cache_of("c")).should be_false

          cold = install_transfers
          cold.size.should eq(2)
          locked_fetch?(cold).should be_true
          cold.join.should contain("origin #{parent}:refs/minecart/#{parent}")
          cold.join.should contain("origin refs/tags/v0.2.0:refs/tags/v0.2.0")
          cached_commits("c").should eq(["commit #{parent}"])
          cached_commits("d").should eq(["commit #{git_commits(:d).first}"])
          cached_git("rev-parse --is-shallow-repository", "c").should eq("true")
          assert_installed "c", "0.2.0", git: parent
          assert_installed "d", "0.2.0"
          File.read("shard.lock").should eq(to_lock_yaml(lock))
        end
      end

      it "makes no fetch at all on a warm cache that holds every locked commit" do
        parent = git_commits(:c).first
        child = git_commits(:d).first
        lock = {c: "0.2.0+git.commit.#{parent}", d: "0.2.0+git.commit.#{child}"}
        with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
          install_transfers.size.should eq(2)

          install_transfers.should be_empty
          File.size("received.pack").should eq(0)

          Shards::Helpers.rm_rf(install_path)
          install_transfers.should be_empty
          assert_installed "c", "0.2.0", git: parent
          assert_installed "d", "0.2.0", git: child
        end
      end

      it "fetches only the locked versions of a locked development dependency" do
        lock = {web: "1.2.0", pg: "0.3.0"}
        with_shard({dependencies: {web: "~> 1.2"}, development_dependencies: {pg: "*"}}, lock) do
          locked_fetch?(install_transfers).should be_true
          assert_installed "web", "1.2.0"
          assert_installed "pg", "0.3.0"
        end
      end

      it "fetches only the locked version when an override names the locked source and a matching version" do
        override = {dependencies: {web: {git: git_url(:web), version: "~> 1.2"}}}
        with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}, override) do
          locked_fetch?(install_transfers).should be_true
          assert_installed "web", "1.2.0"
        end
      end

      it "fetches only the locked version when an override names the fork the lock came from" do
        lock = {awesome: {git: git_url(:forked_awesome), version: "0.1.0"}, d: "0.1.0"}
        override = {dependencies: {awesome: {git: git_url(:forked_awesome)}}}
        with_shard({dependencies: {awesome: "*"}}, lock, override) do
          locked_fetch?(install_transfers).should be_true
          assert_installed "awesome", "0.1.0", source: {git: git_url(:forked_awesome)}
        end
      end

      it "keeps a complete mirror complete when the lock moves to a revision it lacks" do
        create_git_repository "mirrored", "1.0.0"
        with_shard({dependencies: {mirrored: "*"}}) do
          run "git clone --quiet --mirror #{Process.quote(git_url(:mirrored))} #{Process.quote(cache_of("mirrored"))}"
          run "minecart install --no-color"
          cached_git("rev-parse --is-shallow-repository", "mirrored").should eq("false")
          create_git_release "mirrored", "1.1.0"
          File.write("shard.lock", to_lock_yaml({mirrored: "1.1.0"}))

          transfers = install_transfers
          transfers.size.should eq(1)
          transfers.first.should contain("origin refs/tags/v1.1.0:refs/tags/v1.1.0")
          transfers.first.should_not contain("--depth")
          cached_git("rev-parse --is-shallow-repository", "mirrored").should eq("false")
          cached_commits("mirrored").size.should eq(git_commits(:mirrored).size)
          assert_installed "mirrored", "1.1.0"
        end
      end

      it "leaves out an unlocked development dependency with --without-development" do
        lock = {web: "1.2.0"}
        with_shard({dependencies: {web: "~> 1.2"}, development_dependencies: {pg: "*"}}, lock) do
          transfers = install_transfers("--without-development")
          locked_fetch?(transfers).should be_true
          assert_installed "web", "1.2.0"
          refute_installed "pg"
        end
      end
    end

    context "when shard.lock does not satisfy shard.yml" do
      it "fetches the chosen version of an unlocked development dependency that is installed" do
        lock = {web: "1.2.0"}
        with_shard({dependencies: {web: "~> 1.2"}, development_dependencies: {pg: "*"}}, lock) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "web", "1.2.0"
          assert_installed "pg", "0.3.0"
        end
      end

      it "fetches the chosen version and locks a dependency missing from shard.lock" do
        with_shard({dependencies: {web: "*", pg: "*"}}, {web: "1.2.0"}) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "web", "1.2.0"
          assert_installed "pg", "0.3.0"
          File.read("shard.lock").should contain("pg:")
        end
      end

      it "fetches the chosen version when an override names a fork the lock did not come from" do
        lock = {awesome: {git: git_url(:awesome), version: "0.1.0"}, d: "0.1.0"}
        override = {dependencies: {awesome: {git: git_url(:forked_awesome)}}}
        with_shard({dependencies: {awesome: "*"}}, lock, override) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "awesome", "0.1.0", source: {git: git_url(:forked_awesome)}
          assert_locked "awesome", "0.1.0", source: {git: git_url(:forked_awesome)}
        end
      end

      it "fetches the chosen version when a dependency's source differs from its lock entry" do
        lock = {awesome: {git: git_url(:forked_awesome), version: "0.1.0"}, d: "0.1.0"}
        with_shard({dependencies: {awesome: "*"}}, lock) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "awesome", "0.1.0", source: {git: git_url(:awesome)}
          assert_locked "awesome", "0.1.0", source: {git: git_url(:awesome)}
        end
      end

      it "resolves again when the locked version no longer meets the requirement" do
        with_shard({dependencies: {web: "~> 2.0"}}, {web: "1.2.0"}) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "web", "2.1.0"
        end
      end

      it "fetches the chosen version when an override names another version" do
        with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}, {dependencies: {web: {git: git_url(:web), version: "~> 2.0"}}}) do
          chosen_fetch?(install_transfers).should be_true
          assert_installed "web", "2.1.0"
        end
      end

      it "fetches the chosen version when shard.lock has no entries" do
        with_shard({dependencies: {web: "1.2.0"}}) do
          File.write("shard.lock", "version: #{Shards::Lock::CURRENT_VERSION}\nshards: {}\n")
          chosen_fetch?(install_transfers).should be_true
          assert_installed "web", "1.2.0"
        end
      end
    end

    context "when a transitive lock entry conflicts with its parent" do
      it "resolves again instead of failing" do
        parent = git_commits(:c).first
        # c 0.2.0 requires d 0.2.0; the lock still names d 0.1.0.
        lock = {c: "0.2.0+git.commit.#{parent}", d: "0.1.0"}
        with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
          output = run "minecart install --no-color", env: {"GIT_TRACE" => File.expand_path("git.trace")}
          output.should contain("shard.lock holds versions that no longer fit together; resolving them again")
          assert_installed "c", "0.2.0", git: parent
          assert_installed "d", "0.2.0"
          cached_git("rev-parse --is-shallow-repository", "d").should eq("true")
        end
      end

      it "still refuses the same lock with --frozen" do
        parent = git_commits(:c).first
        lock = {c: "0.2.0+git.commit.#{parent}", d: "0.1.0"}
        with_shard({dependencies: {c: {git: git_url(:c), branch: "master"}}}, lock) do
          ex = expect_raises(FailedCommand) { run "minecart install --frozen --no-color" }
          ex.stdout.should contain("Outdated shard.lock (d requirements changed)")
          refute_installed "d"
        end
      end
    end
  end
end
