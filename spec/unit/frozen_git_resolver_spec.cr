require "./spec_helper"
require "../../src/commands/install"

private def pin_source : Shards::GitResolver
  Shards::GitResolver.new("pin", git_url(:pin))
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
    it "adds just the missing pin to a full mirror and restores history on update" do
      source = pin_source
      source.update_local_cache
      shallow = File.join(source.local_path, "shallow")
      File.exists?(shallow).should be_false
      create_git_release "pin", "0.3.0"
      create_git_release "pin", "0.4.0"
      newest = git_commits(:pin).first
      middle = git_commits(:pin)[1]
      source.use_locked_version(version("0.4.0+git.commit.#{newest}"))
      source.update_local_cache
      source.commit_sha1_at(commit(newest)).should eq(newest)
      File.read(shallow).strip.should eq(newest)
      expect_raises(Shards::Error, "Failed git log") { source.commit_sha1_at(commit(middle)) }

      full = pin_source
      full.update_local_cache
      File.exists?(shallow).should be_false
      full.commit_sha1_at(commit(middle)).should eq(middle)
    end

    it "pins the fetched object without naming a branch or tag" do
      source = locked_source
      source.update_local_cache
      Dir.cd(source.local_path) do
        run("git for-each-ref --format=#{Process.quote("%(refname)")}").strip.should eq("refs/minecart/#{git_commits(:pin)[1]}")
      end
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

private def with_frozen_project(valid_digest : Bool = true, & : Shards::Commands::Install, Shards::GitResolver, Shards::GitResolver ->) : Nil
  create_git_repository "pin", "0.1.0", "0.2.0"
  create_git_repository "other", "0.1.0", "0.2.0"
  Dir.cd(tmp_path) do
    File.write "shard.yml", <<-YAML
      name: example
      version: 0.1.0
      dependencies:
        pin:
          git: #{git_url(:pin)}
          commit: #{git_commits(:pin).first}
        other:
          git: #{git_url(:other)}
          version: 0.2.0
      YAML
    pin = Shards::Resolver.find_resolver("git", "pin", git_url(:pin))
    other = Shards::Resolver.find_resolver("git", "other", git_url(:other))
    raise "Expected a Git resolver" unless pin.is_a?(Shards::GitResolver)
    raise "Expected a Git resolver" unless other.is_a?(Shards::GitResolver)
    expected = valid_digest ? Shards::Checksum.compute(git_path(:pin)) : "sha256-v2:#{"0" * 64}"
    Shards::Lock.write([
      Shards::Package.new("pin", pin, next_pin, checksum: expected),
      Shards::Package.new("other", other, version("0.2.0"), checksum: Shards::Checksum.compute(git_path(:other))),
    ], nil, "shard.lock")

    previous = Shards.frozen?
    Shards.frozen = true
    begin
      yield Shards::Commands::Install.new(tmp_path), pin, other
    ensure
      Shards.frozen = previous
    end
  end
end

private def assert_restored_selections(pin : Shards::GitResolver, other : Shards::GitResolver) : Nil
  File.read(File.join(pin.local_path, "shallow")).strip.should eq(git_commits(:pin).first)
  File.read(File.join(other.local_path, "shallow")).strip.should eq(git_commits(:other).first)
  pin.versions_for(Shards::Any).should eq([first_pin])
  pin.spec(first_pin).original_version.should eq(version("0.1.0"))
  File.read(File.join(pin.local_path, "shallow")).lines.sort!.should eq(git_commits(:pin).sort)
  other.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
  File.exists?(File.join(other.local_path, "shallow")).should be_false
end

describe Shards::Commands::Install, tags: %w[git] do
  describe "#run" do
    it "leaves both resolvers free to resolve versions after a frozen install" do
      with_frozen_project do |command, pin, other|
        Dir.exists?(pin.local_path).should be_false
        Dir.exists?(other.local_path).should be_false
        command.run
        Shards.info.installed["pin"].version.should eq(next_pin)
        Shards.info.installed["other"].version.should eq(version("0.2.0"))
        pin.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
        other.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
      end
    end

    context "at the boundary of an existing selection" do
      it "restores an earlier pin and an unrestricted resolver after success" do
        with_frozen_project do |command, pin, other|
          pin.use_locked_version(first_pin)
          pin.versions_for(Shards::Any).should eq([first_pin])
          Dir.exists?(other.local_path).should be_false
          command.run
          Shards.info.installed["pin"].version.should eq(next_pin)
          assert_restored_selections(pin, other)
        end
      end
    end

    context "just past the boundary of a matching checksum" do
      it "restores both shared resolvers after checksum failure" do
        with_frozen_project(valid_digest: false) do |command, pin, other|
          pin.use_locked_version(first_pin)
          pin.versions_for(Shards::Any).should eq([first_pin])
          Dir.exists?(other.local_path).should be_false
          expected = "sha256-v2:#{"0" * 64}"
          digest = Shards::Checksum.compute(git_path(:pin))
          expect_raises(Shards::ChecksumMismatch, "Checksum verification failed for pin.\n  Expected: #{expected}\n  Got:      #{digest}") do
            command.run
          end
          assert_restored_selections(pin, other)
        end
      end
    end
  end
end
