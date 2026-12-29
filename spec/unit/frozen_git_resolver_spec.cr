require "./spec_helper"

private def pin_source : Shards::GitResolver
  Shards::GitResolver.new("pin", git_url(:pin))
end

# A resolver whose cache is a complete mirror, as earlier versions left it.
private def mirrored_source : Shards::GitResolver
  source = pin_source
  run "git clone --quiet --mirror #{Process.quote(git_url(:pin))} #{Process.quote(source.local_path)}"
  source
end

private def first_pin : Shards::Version
  version("0.1.0+git.commit.#{git_commits(:pin)[1]}")
end

private def next_pin : Shards::Version
  version("0.2.0+git.commit.#{git_commits(:pin).first}")
end

private def locked_source(pin : Shards::Version = first_pin) : Shards::GitResolver
  source = pin_source
  source.use_locked_version(pin)
  source
end

private def with_offline_cache(& : ->) : Nil
  previous = Shards.local?
  Shards.local = true
  begin
    yield
  ensure
    Shards.local = previous
  end
end

private def move_first_release : Nil
  Dir.cd(git_path(:pin)) { run "git tag --no-sign --force v0.1.0 HEAD" }
end

# A resolver locked to release 0.1.0 of a cache that another install never gives back.
private def with_a_held_release(& : Shards::GitResolver ->) : Nil
  release = version("0.1.0")
  locked_source(release).update_local_cache
  source = locked_source(release)
  source.wait = -> { }
  File.open("#{source.local_path}.lock", "a") do |held|
    held.flock_exclusive
    yield source
  end
end

private MISSING_PIN_CACHE = %(Missing repository cache for "pin". Please run without --local to fetch it.)

describe Shards::GitResolver, tags: %w[git] do
  before_each do
    create_git_repository "pin", "0.1.0", "0.2.0"
  end

  describe "#use_locked_version" do
    it "selects the earlier pin before prefetch" do
      source = locked_source
      source.versions_for(Shards::Any).should eq([first_pin])
      Dir.exists?(source.local_path).should be_false
    end

    context "at the boundary of a full commit ID" do
      it "checks the new pin when the resolver has already served an earlier lock" do
        source = locked_source
        source.update_local_cache
        source.use_locked_version(next_pin)
        source.spec(next_pin).original_version.should eq(version("0.2.0"))
        source.use_locked_version(first_pin)
        with_offline_cache do
          source.spec(first_pin).original_version.should eq(version("0.1.0"))
        end
      end

      it "selects the exact 40 digits even when the requirement uses a prefix" do
        locked_source.versions_for(commit(git_commits(:pin)[1][0...39])).should eq([first_pin])
      end
    end

    context "when switching between pins and tags" do
      it "refetches an updated outer pin after the inner scope replaces its cache" do
        source = locked_source
        first = git_commits(:pin)[1]
        second = git_commits(:pin).first
        shallow = File.join(source.local_path, "shallow")
        source.update_local_cache
        source.versions_for(Shards::Any).should eq([first_pin])
        File.read(shallow).strip.should eq(first)

        restore = source.use_locked_version(next_pin)
        Dir.cd(source.local_path) { run "git config -- remote.origin.url #{Process.quote(git_url(:other))}" }
        source.spec(next_pin).original_version.should eq(version("0.2.0"))
        source.versions_for(Shards::Any).should eq([next_pin])
        File.read(shallow).strip.should eq(second)
        expect_raises(Shards::Error, "Failed git log") { source.commit_sha1_at(commit(first)) }

        restore.call
        source.versions_for(Shards::Any).should eq([first_pin])
        File.read(shallow).strip.should eq(second)
        source.spec(first_pin).original_version.should eq(version("0.1.0"))
        File.read(shallow).lines.sort!.should eq([first, second].sort)
        source.commit_sha1_at(commit(second)).should eq(second)
      end

      it "rechecks the effective origin offline when restoring a warm pin" do
        locked_source.update_local_cache
        source = locked_source
        source.update_local_cache
        restore = source.use_locked_version(next_pin)
        source.update_local_cache
        Dir.cd(source.local_path) do
          run "git config -- url.#{Process.quote(git_url(:other))}.insteadOf #{Process.quote(git_url(:pin))}"
        end
        restore.call
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { source.spec(first_pin) }
          Dir.cd(source.local_path) { run "git config --unset -- url.#{Process.quote(git_url(:other))}.insteadOf" }
          source.spec(first_pin).original_version.should eq(version("0.1.0"))
        end
      end

      it "restores the previous selection and its pending cache check" do
        source = locked_source
        source.versions_for(Shards::Any).should eq([first_pin])
        restore = source.use_locked_version(version("0.2.0"))
        source.available_releases.should eq(versions(["0.2.0"]))
        restore.call
        source.versions_for(Shards::Any).should eq([first_pin])
        source.spec(first_pin).original_version.should eq(version("0.1.0"))
      end

      it "forgets the earlier list of releases when a lock starts and when it ends" do
        source = pin_source
        source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
        restore = source.use_locked_version(version("0.2.0"))
        source.available_releases.should eq(versions(["0.2.0"]))
        create_git_release "pin", "0.3.0"
        restore.call
        source.available_releases.should eq(versions(["0.1.0", "0.2.0", "0.3.0"]))
      end

      it "selects only the new release after serving a commit and can switch back" do
        source = locked_source
        source.update_local_cache
        source.versions_for(Shards::Any).should eq([first_pin])
        source.use_locked_version(version("0.2.0"))
        source.versions_for(Shards::Any).should eq(versions(["0.2.0"]))
        source.available_releases.should eq(versions(["0.2.0"]))
        source.use_locked_version(first_pin)
        source.versions_for(Shards::Any).should eq([first_pin])
        with_offline_cache { source.spec(first_pin).original_version.should eq(version("0.1.0")) }
      end

      it "selects the release without populating the cache when the commit ID is absent" do
        source = locked_source(version("0.1.0"))
        source.versions_for(Shards::Any).should eq(versions(["0.1.0"]))
        Dir.exists?(source.local_path).should be_false
      end
    end

    context "just past the boundary of a full commit ID" do
      it "keeps tags available for 39 or 41 digits" do
        value = first_pin.value
        [value[0...-1], "#{value}0"].each do |entry|
          source = locked_source(version(entry))
          source.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
          File.exists?(File.join(source.local_path, "shallow")).should be_false
        end
      end
    end
  end

  describe "#versions_for" do
    it "keeps a locked branch at the selected commit" do
      locked_source.versions_for(branch("master")).should eq([first_pin])
    end

    context "at the boundary of an exact version constraint" do
      it "accepts the locked release" do
        locked_source.versions_for(version_req("0.1.0")).should eq([first_pin])
      end
    end

    context "just past the boundary of a matching requirement" do
      it "refuses a different release and a different commit" do
        source = locked_source
        {version_req("0.1.1"), commit(git_commits(:pin).first)}.each do |requirement|
          expect_raises(Shards::LockConflict, "Outdated shard.lock (pin requirements changed). Please run shards update instead.") do
            source.versions_for(requirement)
          end
        end
      end
    end
  end

  describe "#local_path" do
    it "uses the same cache location for a mirror and a locked commit" do
      locked_source.local_path.should eq(pin_source.local_path)
    end

    context "at the boundary of a second lock entry for the same repository" do
      it "shares the object directory across pins" do
        locked_source(next_pin).local_path.should eq(locked_source.local_path)
      end
    end

    context "just past the boundary of the repository path" do
      it "keeps another repository with the same shard name separate" do
        locked_source.update_local_cache
        other = Shards::GitResolver.new("pin", git_url(:other))
        Dir.exists?(other.local_path).should be_false
      end
    end
  end

  describe "#update_local_cache" do
    it "keeps a complete mirror intact for an unchanged tag and refreshes only the moved tag" do
      source = mirrored_source
      source.update_local_cache
      release = version("0.1.0")
      source.use_locked_version(release)
      source.spec(release).original_version.should eq(release)
      File.exists?(File.join(source.local_path, "shallow")).should be_false

      create_git_release "pin", "0.3.0"
      Dir.cd(git_path(:pin)) { run "git tag --no-sign --force v0.1.0 HEAD" }
      source.use_locked_version(release)
      source.spec(release).original_version.should eq(version("0.3.0"))
      source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
      # The moved tag arrives with its history, so the mirror stays complete (#48).
      File.exists?(File.join(source.local_path, "shallow")).should be_false
    end

    it "names the source each time it asks the server: about a moved tag, again under the lock, and for its files" do
      release = version("0.1.0")
      locked_source(release).update_local_cache
      move_first_release
      source = locked_source(release)
      infos = messages_of(:info) { source.update_local_cache }
      infos.should eq(["Fetching #{git_url(:pin)}"] * 3)
      source.spec(release).original_version.should eq(version("0.2.0"))
      File.read_lines(File.join(source.local_path, "shallow")).size.should eq(2)
    end

    it "uses an unchanged tag while another install keeps the cache" do
      with_a_held_release { |source| source.spec(version("0.1.0")).original_version.should eq(version("0.1.0")) }
    end

    it "accepts a moved tag that the server corrects while another install keeps the cache" do
      with_a_held_release do |source|
        chosen = git_commits(:pin)[1]
        move_first_release
        waits = 0_u16
        source.wait = -> do
          waits += 1
          Dir.cd(git_path(:pin)) { run "git tag --no-sign --force v0.1.0 #{chosen}" } if waits == 1199
        end
        source.update_local_cache
        waits.should eq(1199)
        source.commit_sha1_at(Shards::GitTagRef.new("v0.1.0")).should eq(chosen)
      end
    end

    it "fetches nothing when the server corrects a moved tag before the lock is free" do
      release = version("0.1.0")
      locked_source(release).update_local_cache
      chosen = git_commits(:pin)[1]
      move_first_release
      source = locked_source(release)
      File.open("#{source.local_path}.lock", "a") do |held|
        held.flock_exclusive
        source.wait = -> do
          Dir.cd(git_path(:pin)) { run "git tag --no-sign --force v0.1.0 #{chosen}" }
          held.flock_unlock
        end
        source.update_local_cache
      end
      source.commit_sha1_at(Shards::GitTagRef.new("v0.1.0")).should eq(chosen)
      File.read_lines(File.join(source.local_path, "shallow")).should eq([chosen])
    end

    it "stops at a moved tag while another install keeps the cache, and leaves the earlier commit there" do
      with_a_held_release do |source|
        move_first_release
        error = expect_raises(Shards::CacheUnavailable) { source.update_local_cache }
        error.message.should eq(%(Could not write the repository cache for "pin": another Minecart still held #{source.local_path}.lock after 599.5 s. Please run the command again when it is done.))
      end
      source = pin_source
      source.commit_sha1_at(Shards::GitTagRef.new("v0.1.0")).should eq(git_commits(:pin)[1])
      File.read_lines(File.join(source.local_path, "shallow")).size.should eq(1)
    end

    it "adds the missing pin with its history to a full mirror, which stays complete through update" do
      source = mirrored_source
      source.update_local_cache
      source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
      shallow = File.join(source.local_path, "shallow")
      File.exists?(shallow).should be_false
      create_git_release "pin", "0.3.0"
      create_git_release "pin", "0.4.0"
      newest = git_commits(:pin).first
      middle = git_commits(:pin)[1]
      restore = source.use_locked_version(version("0.4.0+git.commit.#{newest}"))
      source.update_local_cache
      source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
      source.commit_sha1_at(commit(newest)).should eq(newest)
      File.exists?(shallow).should be_false
      source.commit_sha1_at(commit(middle)).should eq(middle)

      restore.call
      File.exists?(shallow).should be_false
      source.update_local_cache
      File.exists?(shallow).should be_false
      source.available_releases.should eq(versions(["0.1.0", "0.2.0", "0.3.0", "0.4.0"]))
      source.commit_sha1_at(commit(middle)).should eq(middle)
    end

    it "pins the fetched object without naming a branch or tag" do
      source = locked_source
      source.update_local_cache
      Dir.cd(source.local_path) do
        run("git for-each-ref --format=#{Process.quote("%(refname)")}").strip.should eq("refs/minecart/#{git_commits(:pin)[1]}")
      end
    end

    it "publishes a full mirror after a refused fetch and leaves no staging directory" do
      source = locked_source
      source.update_local_cache
      parent = File.dirname(source.local_path)
      siblings = Dir.children(parent).sort!
      File.read(File.join(source.local_path, "shallow")).strip.should eq(git_commits(:pin)[1])
      target = next_pin
      restore = source.use_locked_version(target)
      File.rename(git_path(:pin), git_path(:offline))
      expect_raises(Shards::Error, "Failed to clone #{git_url(:pin)}") { source.spec(target) }
      Dir.children(parent).sort!.should eq(siblings)
      File.rename(git_path(:offline), git_path(:pin))
      File.read(File.join(source.local_path, "shallow")).strip.should eq(git_commits(:pin)[1])
      Dir.cd(source.local_path) { run "git config -- remote.origin.uploadpack false" }
      source.spec(next_pin).original_version.should eq(version("0.2.0"))
      Dir.children(parent).sort!.should eq(siblings)
      File.exists?(File.join(source.local_path, "shallow")).should be_false
      source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
      restore.call
      with_offline_cache { source.spec(first_pin).original_version.should eq(version("0.1.0")) }
    end

    context "at the boundary of an offline cache hit" do
      it "serves the same commit after reopening the cache" do
        locked_source.update_local_cache
        with_offline_cache do
          source = locked_source
          source.update_local_cache
          source.spec(first_pin).original_version.should eq(version("0.1.0"))
        end
      end
    end

    context "just past the boundary of an offline cache hit" do
      it "refuses a malformed origin offline and rebuilds the cache online" do
        source = locked_source
        source.update_local_cache
        invalid = "https://example.invalid:bad/pin.git"
        Dir.cd(source.local_path) { run "git config -- remote.origin.url #{Process.quote(invalid)}" }
        source.use_locked_version(first_pin)
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { source.spec(first_pin) }
          Dir.cd(source.local_path) { run("git config --get remote.origin.url").strip.should eq(invalid) }
        end
        source.spec(first_pin).original_version.should eq(version("0.1.0"))
        Dir.cd(source.local_path) { run("git config --get remote.origin.url").strip.should eq(git_url(:pin)) }
      end

      it "refuses a missing origin offline and rebuilds the cache online" do
        source = locked_source
        source.update_local_cache
        Dir.cd(source.local_path) { run "git config --unset remote.origin.url" }
        source.use_locked_version(next_pin)
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { source.update_local_cache }
          source.commit_sha1_at(commit(git_commits(:pin)[1])).should eq(git_commits(:pin)[1])
        end
        source.update_local_cache
        Dir.cd(source.local_path) { run("git config --get remote.origin.url").strip.should eq(git_url(:pin)) }
        source.spec(next_pin).original_version.should eq(version("0.2.0"))
        expect_raises(Shards::Error, "Failed git log") { source.commit_sha1_at(commit(git_commits(:pin)[1])) }
      end

      it "requires the exact tag offline even when its commit is cached" do
        locked_source.update_local_cache
        tag = version("0.1.0")
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { locked_source(tag).update_local_cache }
          locked_source.spec(first_pin).original_version.should eq(tag)
        end
        locked_source(tag).update_local_cache
        with_offline_cache { locked_source(tag).spec(tag).original_version.should eq(tag) }
      end

      it "rechecks a previously accepted origin after a local URL rewrite" do
        locked_source.update_local_cache
        source = locked_source
        source.update_local_cache
        Dir.cd(source.local_path) do
          run "git config url.#{Process.quote(git_url(:other))}.insteadOf #{Process.quote(git_url(:pin))}"
        end
        with_offline_cache do
          source.use_locked_version(first_pin)
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { source.update_local_cache }
        end
      end

      it "refuses a missing commit and preserves the first pin" do
        locked_source.update_local_cache
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { locked_source(next_pin).update_local_cache }
          locked_source.spec(first_pin).original_version.should eq(version("0.1.0"))
        end
      end
    end
  end

  describe "#read_spec" do
    it "reads the manifest of the locked commit" do
      locked_source.spec(first_pin).original_version.should eq(version("0.1.0"))
    end

    context "at the boundary of the newest commit" do
      it "reads the manifest after the pin advances" do
        locked_source.update_local_cache
        locked_source(next_pin).spec(next_pin).original_version.should eq(version("0.2.0"))
      end
    end

    context "just past the boundary of the cached tree" do
      it "refuses to read the parent of the locked tip" do
        expect_raises(Shards::Error, "Failed git ls-tree") { locked_source(next_pin).read_spec(first_pin) }
      end
    end
  end

  describe "#commit_sha1_at" do
    it "reports the exact selected object" do
      source = locked_source
      source.update_local_cache
      sha = git_commits(:pin)[1]
      source.commit_sha1_at(commit(sha)).should eq(sha)
    end

    context "at the boundary of two cached objects" do
      it "keeps the first commit addressable after the second fetch" do
        source = locked_source
        source.update_local_cache
        locked_source(next_pin).update_local_cache
        sha = git_commits(:pin)[1]
        source.commit_sha1_at(commit(sha)).should eq(sha)
      end
    end

    context "just past the boundary of a cached commit" do
      it "does not resolve the unfetched tip" do
        source = locked_source
        source.update_local_cache
        expect_raises(Shards::Error, "Failed git log") { source.commit_sha1_at(commit(git_commits(:pin).first)) }
      end
    end
  end

  describe "#tree_hash_for" do
    it "preserves the legacy Git tree digest of the selected commit" do
      expected = Dir.cd(git_path(:pin)) { run("git rev-parse v0.1.0^{tree}").strip }
      locked_source.checksum_for(first_pin).should eq("git-tree:#{expected}")
    end

    context "at the boundary of a one-commit cache" do
      it "computes the new root tree without its parent" do
        expected = Dir.cd(git_path(:pin)) { run("git rev-parse HEAD^{tree}").strip }
        locked_source(next_pin).tree_hash_for(next_pin).should eq(expected)
      end
    end

    context "just past the boundary of a one-commit cache" do
      it "cannot supply the parent tree" do
        expect_raises(Shards::Error, "Failed git rev-parse") { locked_source(next_pin).tree_hash_for(first_pin) }
      end
    end
  end

  describe "#latest_version_for_ref" do
    it "reads a locked object by its full ID" do
      locked_source.latest_version_for_ref(commit(git_commits(:pin)[1])).should eq(first_pin)
    end

    context "at the boundary of a move to the latest commit" do
      it "resolves the new pin by ID" do
        locked_source(next_pin).latest_version_for_ref(commit(git_commits(:pin).first)).should eq(next_pin)
      end
    end

    context "just past the boundary of a commit-only fetch" do
      it "leaves the branch unavailable" do
        expect_raises(Shards::Error, %(Could not find branch master for shard "pin" in the repository #{git_url(:pin)})) do
          locked_source.latest_version_for_ref(branch("master"))
        end
      end
    end
  end

  describe "#available_releases" do
    it "restores the release list for version resolution" do
      locked_source.update_local_cache
      pin_source.available_releases.should eq(versions(["0.1.0", "0.2.0"]))
    end

    context "at the boundary of a tagged commit" do
      it "leaves the tag out of the frozen cache" do
        locked_source.available_releases.should be_empty
      end
    end

    context "just past the boundary of a usable cache" do
      it "reports the missing cache offline" do
        with_offline_cache do
          expect_raises(Shards::Error, MISSING_PIN_CACHE) { locked_source.available_releases }
        end
      end
    end
  end
end

describe "Frozen install process", tags: %w[git] do
  it "restores both shared resolvers on success, with a prior pin and after failure" do
    program = File.expand_path("../support/frozen_install_process.cr", __DIR__)
    output = run "#{Process.quote(Shards.crystal_bin)} run #{Process.quote(program)} -- --no-color"
    output.should contain("3 examples, 0 failures, 0 errors, 0 pending")
  end
end
