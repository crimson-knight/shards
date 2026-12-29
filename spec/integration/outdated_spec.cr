require "./spec_helper"

# How many objects the servers sent in each fetch, one of them for each project folder.
private def objects_sent_by(command : String) : Array(UInt32)
  trace = File.expand_path("events.trace")
  File.write(trace, "")
  run command, env: {"GIT_TRACE2_EVENT" => trace}
  File.read(trace).scan(/"key":"write_pack_file\/wrote","value":"(\d+)"/).map(&.[1].to_u32)
end

private def commits_in_cache(shard : String) : Array(String)
  path = Shards::GitResolver.new(shard, git_url(shard)).local_path
  format = Process.quote("%(objecttype) %(objectname)")
  run("git -C #{Process.quote(path)} cat-file --batch-all-objects --batch-check=#{format}").lines.compact_map(&.lchop?("commit "))
end

# Installs release 0.1.0, and then *list_of_releases* and a later commit of the
# default branch appear on the server. Each has a file of its own.
private def with_later_releases(library : String, list_of_releases : Array(String), & : ->) : Nil
  create_git_repository library, "0.1.0"
  Dir.cd(git_path(library)) { run "git config uploadpack.allowFilter true" }
  with_shard({dependencies: {library => "*"}}, {library => "0.1.0"}) do
    run "minecart install"
    list_of_releases.each do |release|
      create_file library, "release-#{release}", release
      create_git_release library, release
    end
    create_file library, "tip", "tip"
    create_git_commit library, "tip"
    yield
  end
end

describe "outdated" do
  it "up to date" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("I: Dependencies are up to date!")
    end
  end

  it "not latest version" do
    with_shard({dependencies: {orm: "*"}}, {orm: "0.3.1"}) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * orm (installed: 0.3.1, available: 0.5.0)")
    end
  end

  it "no releases" do
    commit = git_commits("missing").first
    with_shard({dependencies: {missing: "*"}}, {missing: "0.1.0+git.commit.#{commit}"}) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("I: Dependencies are up to date!")
    end
  end

  it "available version matching pessimistic operator" do
    with_shard({dependencies: {orm: "~> 0.3.0"}}, {orm: "0.3.1"}) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * orm (installed: 0.3.1, available: 0.3.2, latest: 0.5.0)")
    end
  end

  it "reports new prerelease" do
    with_shard({dependencies: {unstable: "0.3.0.alpha"}}) do
      run "shards install"
    end
    with_shard({dependencies: {unstable: "~> 0.3.0.alpha"}}) do
      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * unstable (installed: 0.3.0.alpha, available: 0.3.0.beta)")
    end
  end

  it "won't report prereleases by default" do
    with_shard({dependencies: {preview: "*"}}, {preview: "0.2.0"}) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * preview (installed: 0.2.0, available: 0.3.0)")
    end
  end

  it "reports prereleases when asked" do
    with_shard({dependencies: {preview: "*"}}, {preview: "0.2.0"}) do
      run "shards install"

      stdout = run "shards outdated --pre --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * preview (installed: 0.2.0, available: 0.4.0.a)")
    end
  end

  it "fails when source has changed" do
    with_shard({dependencies: {awesome: "0.1.0"}}) do
      run "shards install"
    end

    with_shard({dependencies: {awesome: {git: git_url(:forked_awesome)}}}) do
      ex = expect_raises(FailedCommand) { run "shards outdated --no-color" }
      ex.stdout.should contain("Outdated shard.lock (awesome source changed)")
    end
  end

  it "fails when requirements would require an update" do
    with_shard({dependencies: {awesome: "0.1.0"}}) do
      run "shards install"
    end

    with_shard({dependencies: {awesome: "0.2.0"}}) do
      ex = expect_raises(FailedCommand) { run "shards outdated --no-color" }
      ex.stdout.should contain("Outdated shard.lock (awesome requirements changed)")
    end
  end

  it "fails when requirements would require an update due to override" do
    metadata = {dependencies: {awesome: "0.1.0"}}

    with_shard(metadata) do
      run "shards install"
    end

    override = {dependencies: {awesome: "0.2.0"}}

    with_shard(metadata, nil, override) do
      ex = expect_raises(FailedCommand) { run "shards outdated --no-color" }
      ex.stdout.should contain("Outdated shard.lock (awesome requirements changed)")
    end
  end

  it "not latest version in override (same source)" do
    metadata = {dependencies: {awesome: "0.1.0"}}
    lock = {awesome: "0.1.0"}
    override = {dependencies: {awesome: "*"}}

    with_shard(metadata, lock, override) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * awesome (installed: 0.1.0, available: 0.3.0)")
    end
  end

  it "not latest version in override (different source)" do
    metadata = {dependencies: {awesome: "0.1.0"}}
    lock = {awesome: {version: "0.1.0", git: git_url(:forked_awesome)}}
    override = {dependencies: {awesome: {git: git_url(:forked_awesome)}}}

    with_shard(metadata, lock, override) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("W: Outdated dependencies:")
      stdout.should contain("  * awesome (installed: 0.1.0, available: 0.2.0)")
    end
  end

  it "up to date in override" do
    metadata = {dependencies: {awesome: "0.1.0"}}
    lock = {awesome: {version: "0.2.0", git: git_url(:forked_awesome)}}
    override = {dependencies: {awesome: {git: git_url(:forked_awesome)}}}

    with_shard(metadata, lock, override) do
      run "shards install"

      stdout = run "shards outdated --no-color"
      stdout.should contain("I: Dependencies are up to date!")
    end
  end

  describe "#run" do
    it "compares versions without fetching the files of a newer one" do
      with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
        run "shards install"
        stdout = run "shards outdated --no-color"
        stdout.should contain("  * web (installed: 1.2.0, available: 2.1.0)")
        stdout.should contain("I: Fetching web HEAD")
        stdout.should_not contain("Fetching web tag")
      end
    end

    it "receives the shard.yml files of several releases, and the files of the default branch" do
      with_later_releases("counted", ["0.2.0", "0.3.0"]) do
        # Three commits, their folders and the `src` they share; their three
        # shard.yml; the commit, folder and four new files of the tip.
        objects_sent_by("minecart outdated --no-color").should eq([7_u32, 3_u32, 6_u32])
        tip, _, _, installed = git_commits(:counted)
        commits_in_cache("counted").sort!.should eq([tip, installed].sort)
      end
    end

    context "at the boundary of a single release" do
      it "receives the files of that release too" do
        with_later_releases("alone", ["0.2.0"]) do
          Dir.cd(git_path(:alone)) { run "git tag -d v0.1.0" }
          # The commit, folder and two new files of the release; then those of
          # the tip, with one new file.
          objects_sent_by("minecart outdated --no-color").should eq([4_u32, 3_u32])
          commits_in_cache("alone").sort!.should eq(git_commits(:alone).sort)
        end
      end
    end

    context "at the boundary of the newest release" do
      it "reports nothing and fetches no files of a release either" do
        with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}) do
          run "shards install"
          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
          stdout.should_not contain("Fetching web tag")
        end
      end
    end

    context "just past the boundary of the locked requirement" do
      it "stops with an outdated lock" do
        with_shard({dependencies: {web: "*"}}, {web: "1.2.0"}) do
          run "shards install"
          File.write "shard.yml", to_shard_yaml({dependencies: {web: "~> 2.0"}})
          ex = expect_raises(FailedCommand) { run "shards outdated --no-color" }
          ex.stdout.should contain("E: Outdated shard.lock (web requirements changed)")
        end
      end
    end
  end

  describe "non-release" do
    describe "without releases" do
      it "latest any" do
        with_shard({dependencies: {missing: "*"}}, {missing: "0.1.0+git.commit.#{git_commits("missing").first}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
        end
      end

      it "latest branch" do
        with_shard({dependencies: {missing: {git: git_url("missing"), branch: "master"}}}, {missing: "0.1.0+git.commit.#{git_commits("missing").first}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
        end
      end

      it "latest commit" do
        with_shard({dependencies: {missing: {git: git_url("missing"), commit: git_commits("missing").first}}}, {missing: "0.1.0+git.commit.#{git_commits("missing").first}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
        end
      end

      it "outdated any" do
        commits = git_commits("inprogress")
        with_shard({dependencies: {inprogress: "*"}}, {inprogress: "0.1.0+git.commit.#{commits[1]}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("W: Outdated dependencies:")
          stdout.should contain("  * inprogress (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.1.0 at #{commits.first[0..6]})")
        end
      end

      it "outdated branch" do
        commits = git_commits("inprogress")
        with_shard({dependencies: {inprogress: {git: git_url("inprogress"), branch: "master"}}}, {inprogress: "0.1.0+git.commit.#{commits[1]}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("W: Outdated dependencies:")
          stdout.should contain("  * inprogress (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.1.0 at #{commits.first[0..6]})")
        end
      end

      it "outdated commit" do
        commits = git_commits("inprogress")
        with_shard({dependencies: {inprogress: {git: git_url("inprogress"), commit: commits[1]}}}, {inprogress: "0.1.0+git.commit.#{commits[1]}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("W: Outdated dependencies:")
          stdout.should contain("  * inprogress (installed: 0.1.0 at #{commits[1][0..6]}")
          # TODO: commit
          # stdout.should contain("  * inprogress (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.1.0 at #{commits.first[0..6]})")
        end
      end
    end

    describe "with previous releases" do
      it "outdated any" do
        commits = git_commits("heading")
        with_shard({dependencies: {heading: "*"}}, {heading: "0.1.0+git.commit.#{commits[1]}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("W: Outdated dependencies:")
          stdout.should contain("  * heading (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.1.0)")
          # TODO: stdout.should contain("  * heading (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.1.0 at #{commits.first[0..6]})")
        end
      end

      it "latest any" do
        commits = git_commits("heading")
        with_shard({dependencies: {heading: "*"}}, {heading: "0.1.0+git.commit.#{commits.first}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
        end
      end

      it "latest branch" do
        commits = git_commits("heading")
        with_shard({dependencies: {heading: {git: git_url("heading"), branch: "master"}}}, {heading: "0.1.0+git.commit.#{commits.first}"}) do
          run "shards install"

          stdout = run "shards outdated --no-color"
          stdout.should contain("I: Dependencies are up to date!")
        end
      end
    end

    it "outdated any with new release" do
      commits = git_commits("release_hist")
      with_shard({dependencies: {release_hist: "*"}}, {release_hist: "0.1.0+git.commit.#{commits[1]}"}) do
        run "shards install"

        stdout = run "shards outdated --no-color"
        stdout.should contain("W: Outdated dependencies:")
        stdout.should contain("  * release_hist (installed: 0.1.0 at #{commits[1][0..6]}, available: 0.2.0)")
      end
    end

    it "outdated branch without new release" do
      installed_commit = git_commits("branched", "feature")[1]
      branch_head = git_commits("branched", "feature").first
      with_shard({dependencies: {branched: {git: git_url("branched"), branch: "feature"}}}, {branched: "0.1.0+git.commit.#{installed_commit}"}) do
        run "shards install"

        stdout = run "shards outdated --no-color"
        stdout.should contain("W: Outdated dependencies:")
        stdout.should contain("  * branched (installed: 0.1.0 at #{installed_commit[0..6]}, available: 0.1.0 at #{branch_head[0..6]}, latest: 0.2.0)")
      end
    end

    it "latest branch with release on HEAD" do
      branch_head = git_commits("branched", "feature").first
      with_shard({dependencies: {branched: {git: git_url("branched"), branch: "feature"}}}, {branched: "0.1.0+git.commit.#{branch_head}"}) do
        run "shards install"

        stdout = run "shards outdated --no-color"
        stdout.should contain("W: Outdated dependencies:")
        stdout.should contain("  * branched (installed: 0.1.0 at #{branch_head[0..6]}, latest: 0.2.0)")
      end
    end
  end
end
