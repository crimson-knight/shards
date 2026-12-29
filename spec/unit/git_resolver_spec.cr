require "./spec_helper"
require "../support/test_volume"

private def resolver(name)
  Shards::GitResolver.new(name, git_url(name))
end

private class InvalidTreeResolver < Shards::GitResolver
  def tree_hash_for(version : Shards::Version) : String
    ""
  end
end

# While it builds its cache, another install publishes one with release 0.1.0.
private class OvertakenResolver < Shards::GitResolver
  private def create_repository(path : String) : Nil
    super
    resolver(name).tree_hash_for(Shards::Version.new("0.1.0")) unless Dir.exists?(local_path)
  end
end

module Shards
  # Allow overriding `source` for the specs
  class GitResolver
    def source=(@source)
    end
  end

  describe GitResolver, tags: %w[git] do
    before_each do
      create_git_repository "empty"
      create_git_commit "empty", "initial release"

      create_git_repository "unreleased"
      create_git_version_commit "unreleased", "0.1.0"
      checkout_new_git_branch "unreleased", "branch"
      create_git_commit "unreleased", "testing"
      checkout_git_branch "unreleased", "master"

      create_git_repository "library", "0.0.1", "0.1.0", "0.1.1", "0.1.2", "0.2.0"

      # Create a version tag not prefixed by 'v' which should be ignored
      create_git_tag "library", "99.9.9"
    end

    describe "#install_verified_sources" do
      it "uses the verified digest from the selected store" do
        library = resolver("library")
        digest = library.install_verified_sources(version("0.1.2"), install_path("library"))
        digest.should eq(library.verified_tree_record(version("0.1.2")).digest)
      end

      context "at the boundary of the first tagged tree" do
        it "uses that revision's files" do
          library = resolver("library")
          digest = library.install_verified_sources(version("0.0.1"), install_path("library"))
          root = TreeStore.in_cache.files_path(library.tree_hash_for(version("0.0.1")))
          digest.should eq(Checksum.compute(root))
        end
      end

      context "just past the boundary of a valid tree" do
        it "refuses a missing tree id before extraction" do
          library = InvalidTreeResolver.new("library", git_url("library"))
          expect_raises(TreeStore::InvalidTreeId, %(Not a Git tree id: "")) do
            library.install_verified_sources(version("0.1.2"), install_path("library"))
          end
        end
      end
    end

    describe "#with_verified_tree" do
      it "uses the verified digest from the selected store" do
        library = resolver("library")
        digest = library.with_verified_tree(version("0.1.2"), &.digest)
        digest.should eq(library.verified_tree_record(version("0.1.2")).digest)
      end

      context "at the boundary of the first tagged tree" do
        it "uses that revision's files" do
          library = resolver("library")
          digest = library.with_verified_tree(version("0.0.1"), &.digest)
          root = TreeStore.in_cache.files_path(library.tree_hash_for(version("0.0.1")))
          digest.should eq(Checksum.compute(root))
        end
      end

      context "just past the boundary of a valid tree" do
        it "refuses a missing tree id before extraction" do
          library = InvalidTreeResolver.new("library", git_url("library"))
          expect_raises(TreeStore::InvalidTreeId, %(Not a Git tree id: "")) do
            library.with_verified_tree(version("0.1.2"), &.digest)
          end
        end
      end
    end

    describe "#verified_tree_record" do
      it "uses the verified digest from the selected store" do
        library = resolver("library")
        digest = library.verified_tree_record(version("0.1.2")).digest
        digest.should eq(library.verified_tree_record(version("0.1.2")).digest)
      end

      context "at the boundary of the first tagged tree" do
        it "uses that revision's files" do
          library = resolver("library")
          digest = library.verified_tree_record(version("0.0.1")).digest
          root = TreeStore.in_cache.files_path(library.tree_hash_for(version("0.0.1")))
          digest.should eq(Checksum.compute(root))
        end
      end

      context "just past the boundary of a valid tree" do
        it "refuses a missing tree id before extraction" do
          library = InvalidTreeResolver.new("library", git_url("library"))
          expect_raises(TreeStore::InvalidTreeId, %(Not a Git tree id: "")) do
            library.verified_tree_record(version("0.1.2")).digest
          end
        end
      end
    end

    # Without a lock, on an empty cache (see also `git_fetch_spec.cr`).
    describe "#versions_for" do
      it "lists every matching release and leaves no files in the cache or the temporary folder" do
        library = resolver("library")
        library.versions_for(version_req("~> 0.1.0")).should eq(versions(["0.1.0", "0.1.1", "0.1.2"]))
        library.spec(version("0.1.1")).original_version.should eq(version("0.1.1"))
        Dir.exists?(library.local_path).should be_false
        own_folders = Dir.children(Dir.tempdir).select do |file|
          file.includes?("-#{Process.pid}-") && file.ends_with?("minecart-manifests")
        end
        own_folders.should be_empty
      end

      it "reads annotated tags, equal tags and releases without a shard.yml together" do
        create_git_repository "mixed"
        create_git_release "mixed", "0.1.0", false
        create_git_version_commit "mixed", "0.2.0"
        Dir.cd(git_path("mixed")) { run "git tag --no-sign -a -m annotated v0.2.0" }
        create_git_tag "mixed", "v0.2.1"
        mixed = resolver("mixed")
        mixed.versions_for(Any).should eq(versions(["0.1.0", "0.2.0", "0.2.1"]))
        mixed.read_spec(version("0.1.0")).should be_nil
        mixed.read_spec(version("0.2.0")).to_s.should contain("version: 0.2.0")
        mixed.spec(version("0.2.1")).original_version.should eq(version("0.2.0"))
        Dir.exists?(mixed.local_path).should be_false
      end

      context "at the boundary of a single candidate" do
        it "fetches that release whole when its spec is read" do
          library = resolver("library")
          library.versions_for(version_req("~> 0.2.0")).should eq(versions(["0.2.0"]))
          library.spec(version("0.2.0")).original_version.should eq(version("0.2.0"))
          File.read(File.join(library.local_path, "shallow")).strip.should eq(git_commits("library").first)
        end
      end

      context "just past the boundary of the released versions" do
        it "returns nothing for a version that was never released" do
          resolver("library").versions_for(version_req("~> 0.3.0")).should be_empty
        end
      end
    end

    describe "#prefetch" do
      it "fetches the only candidate whole, so that solving needs no server" do
        library = resolver("library")
        library.prefetch(version_req("~> 0.2.0"))
        File.rename(git_path("library"), git_path("gone"))
        library.tree_hash_for(version("0.2.0")).size.should eq(40)
      end

      context "at the boundary of several candidates" do
        it "reads their specs and leaves the cache empty" do
          library = resolver("library")
          library.prefetch(Any)
          File.rename(git_path("library"), git_path("gone"))
          library.spec(version("0.0.1")).original_version.should eq(version("0.0.1"))
          Dir.exists?(library.local_path).should be_false
        end
      end

      context "just past the boundary of --local" do
        it "leaves a missing cache to the step that reads it" do
          Shards.local = true
          begin
            library = resolver("library")
            library.prefetch(Any)
            expect_raises(Error, %(Missing repository cache for "library". Please run without --local to fetch it.)) { library.available_releases }
          ensure
            Shards.local = false
          end
        end
      end
    end

    describe "#latest_version_for_ref" do
      it "names the version and the commit of the default branch" do
        tip = git_commits("library").first
        resolver("library").latest_version_for_ref(nil).should eq(version("0.2.0+git.commit.#{tip}"))
      end

      context "at the boundary of the tip of a branch" do
        it "fetches the tip alone and follows the branch when it moves" do
          resolver("library").latest_version_for_ref(branch("master"))
          create_git_release "library", "0.3.0"
          library = resolver("library")
          tip = git_commits("library").first
          library.latest_version_for_ref(branch("master")).should eq(version("0.3.0+git.commit.#{tip}"))
          library.commit_sha1_at(branch("master")).should eq(tip)
        end
      end

      context "just past the boundary of the listed refs" do
        it "names a branch and a commit that the server lacks" do
          source = git_url("library")
          expect_raises(Error, %(Could not find branch gone for shard "library" in the repository #{source})) do
            resolver("library").latest_version_for_ref(branch("gone"))
          end
          expect_raises(Error, %(Could not find commit #{"0" * 40} for shard "library" in the repository #{source})) do
            resolver("library").latest_version_for_ref(commit("0" * 40))
          end
        end

        it "names a branch that the server removed, though the cache still has it" do
          checkout_new_git_branch "library", "short-lived"
          resolver("library").latest_version_for_ref(branch("short-lived"))
          checkout_git_branch "library", "master"
          Dir.cd(git_path("library")) { run "git branch -D short-lived" }
          expect_raises(Error, %(Could not find branch short-lived for shard "library" in the repository #{git_url("library")})) do
            resolver("library").latest_version_for_ref(branch("short-lived"))
          end
        end
      end
    end

    describe "#tree_hash_for" do
      it "fetches the release and reads its tree" do
        library = resolver("library")
        expected = Dir.cd(git_path("library")) { run("git rev-parse v0.1.0^{tree}").strip }
        library.tree_hash_for(version("0.1.0")).should eq(expected)
      end

      context "at the boundary of a second commit in the same cache" do
        it "adds it beside the first" do
          library = resolver("library")
          library.tree_hash_for(version("0.1.0"))
          library.tree_hash_for(version("0.2.0"))
          File.read(File.join(library.local_path, "shallow")).lines.size.should eq(2)
        end
      end

      context "just past the boundary of the released versions" do
        it "names the missing tag" do
          expect_raises(Error, %(Could not find tag v9.9.9 for shard "library" in the repository #{git_url("library")})) do
            resolver("library").tree_hash_for(version("9.9.9"))
          end
        end
      end
    end

    describe "a cache folder that cannot be created" do
      it "names the library and the folder instead of blaming the server" do
        library = resolver("library")
        Shards::Helpers.rm_rf(File.dirname(library.local_path))
        blocked = File.dirname(library.local_path)
        Dir.mkdir_p(File.dirname(blocked))
        File.write(blocked, "")
        begin
          expect_raises(Error, %(Could not write the repository cache for "library": Unable to create directory: '#{blocked.inspect_unquoted}')) do
            library.tree_hash_for(version("0.1.0"))
          end
        ensure
          File.delete(blocked)
        end
      end
    end

    describe "a cache that another process is adding to" do
      it "adds its commit to the cache that another install published first" do
        library = OvertakenResolver.new("library", git_url("library"))
        library.tree_hash_for(version("0.2.0")).should eq(resolver("library").tree_hash_for(version("0.2.0")))
        File.read_lines(File.join(library.local_path, "shallow")).size.should eq(2)
      end

      it "waits for shallow.lock and then fetches" do
        library = resolver("library")
        library.tree_hash_for(version("0.1.0"))
        lock = File.join(library.local_path, "shallow.lock")
        File.write(lock, "")
        spawn do
          sleep 600.milliseconds
          File.delete(lock)
        end
        library.tree_hash_for(version("0.2.0"))
        File.exists?(File.join(library.local_path, "shallow")).should be_true
      end

      it "takes a full mirror when the lock stays, as after a crash" do
        library = resolver("library")
        library.tree_hash_for(version("0.1.0"))
        File.write(File.join(library.local_path, "shallow.lock"), "")
        previous = GitResolver.shallow_lock_pause
        GitResolver.shallow_lock_pause = 0.seconds
        begin
          library.tree_hash_for(version("0.2.0"))
        ensure
          GitResolver.shallow_lock_pause = previous
        end
        Dir.cd(library.local_path) { run("git rev-parse --is-shallow-repository").strip.should eq("false") }
      end
    end

    describe GitCommitRef do
      it "#full? needs exactly 40 lowercase digits" do
        commit("a" * 40).full?.should be_true
      end

      context "at the boundary of 40 digits" do
        it "#full? accepts them" { commit("0123456789" * 4).full?.should be_true }
      end

      context "just past the boundary of 40 digits" do
        it "#full? refuses 39, 41 and other letters" do
          {"a" * 39, "a" * 41, "A" * 40, "g" * 40, "#{"a" * 40}\n"}.each { |id| commit(id).full?.should be_false }
        end
      end
    end

    it "normalizes github bitbucket gitlab sources" do
      # deal with case insensitive paths
      GitResolver.normalize_key_source("github", "repo/path").should eq({"git", "https://github.com/repo/path.git"})
      GitResolver.normalize_key_source("github", "rEpo/pAth").should eq({"git", "https://github.com/repo/path.git"})
      GitResolver.normalize_key_source("github", "REPO/PATH").should eq({"git", "https://github.com/repo/path.git"})
      GitResolver.normalize_key_source("bitbucket", "repo/path").should eq({"git", "https://bitbucket.com/repo/path.git"})
      GitResolver.normalize_key_source("bitbucket", "rEpo/pAth").should eq({"git", "https://bitbucket.com/repo/path.git"})
      GitResolver.normalize_key_source("bitbucket", "REPO/PATH").should eq({"git", "https://bitbucket.com/repo/path.git"})
      GitResolver.normalize_key_source("gitlab", "repo/path").should eq({"git", "https://gitlab.com/repo/path.git"})
      GitResolver.normalize_key_source("gitlab", "rEpo/pAth").should eq({"git", "https://gitlab.com/repo/path.git"})
      GitResolver.normalize_key_source("gitlab", "REPO/PATH").should eq({"git", "https://gitlab.com/repo/path.git"})
      GitResolver.normalize_key_source("codeberg", "REPO/PATH").should eq({"git", "https://codeberg.org/repo/path.git"})

      # normalise full git paths
      GitResolver.normalize_key_source("git", "HTTPS://User:Pass@Github.com/Repo/Path.git?Shallow=true")[1].should eq "https://User:Pass@github.com/repo/path.git?Shallow=true"
      GitResolver.normalize_key_source("git", "HTTPS://User:Pass@Bitbucket.com/Repo/Path.Git?Shallow=true")[1].should eq "https://User:Pass@bitbucket.com/repo/path.git?Shallow=true"
      GitResolver.normalize_key_source("git", "HTTPS://User:Pass@Gitlab.com/Repo/Path?Shallow=true")[1].should eq "https://User:Pass@gitlab.com/repo/path.git?Shallow=true"
      GitResolver.normalize_key_source("git", "HTTPS://User:Pass@www.Github.com/Repo/Path?Shallow=true")[1].should eq "https://User:Pass@github.com/repo/path.git?Shallow=true"
      GitResolver.normalize_key_source("git", "HTTPS://User:Pass@codeBerg.org/Repo/Path.Git?Shallow=true")[1].should eq "https://User:Pass@codeberg.org/repo/path.git?Shallow=true"

      # don't normalise other domains
      GitResolver.normalize_key_source("git", "HTTPs://mygitserver.com/Repo.git").should eq({"git", "HTTPs://mygitserver.com/Repo.git"})

      # don't change protocol from ssh
      GitResolver.normalize_key_source("git", "ssh://git@github.com/Repo/Path?Shallow=true").should eq({"git", "ssh://git@github.com/Repo/Path?Shallow=true"})
    end

    it "available releases" do
      resolver("empty").available_releases.should be_empty
      resolver("library").available_releases.should eq(versions ["0.0.1", "0.1.0", "0.1.1", "0.1.2", "0.2.0"])
    end

    it "latest version for ref" do
      expect_raises(Shards::Error, "No shard.yml was found for shard \"empty\" at commit #{git_commits(:empty)[0]}") do
        resolver("empty").latest_version_for_ref(branch "master")
      end
      expect_raises(Shards::Error, "No shard.yml was found for shard \"empty\" at commit #{git_commits(:empty)[0]}") do
        resolver("empty").latest_version_for_ref(nil)
      end
      resolver("unreleased").latest_version_for_ref(branch "master").should eq(version "0.1.0+git.commit.#{git_commits(:unreleased)[0]}")
      resolver("unreleased").latest_version_for_ref(branch "branch").should eq(version "0.1.0+git.commit.#{git_commits(:unreleased, "branch")[0]}")
      resolver("unreleased").latest_version_for_ref(nil).should eq(version "0.1.0+git.commit.#{git_commits(:unreleased)[0]}")
      resolver("library").latest_version_for_ref(branch "master").should eq(version "0.2.0+git.commit.#{git_commits(:library)[0]}")
      resolver("library").latest_version_for_ref(nil).should eq(version "0.2.0+git.commit.#{git_commits(:library)[0]}")
      expect_raises(Shards::Error, "Could not find branch foo for shard \"library\" in the repository #{git_url(:library)}") do
        resolver("library").latest_version_for_ref(branch "foo")
      end
    end

    it "versions for" do
      expect_raises(Shards::Error, "No shard.yml was found for shard \"empty\" at commit #{git_commits(:empty)[0]}") do
        resolver("empty").versions_for(Any)
      end
      resolver("library").versions_for(Any).should eq(versions ["0.0.1", "0.1.0", "0.1.1", "0.1.2", "0.2.0"])
      resolver("library").versions_for(VersionReq.new "~> 0.1.0").should eq(versions ["0.1.0", "0.1.1", "0.1.2"])
      resolver("library").versions_for(branch "master").should eq(versions ["0.2.0+git.commit.#{git_commits(:library)[0]}"])
      resolver("unreleased").versions_for(branch "master").should eq(versions ["0.1.0+git.commit.#{git_commits(:unreleased)[0]}"])
      resolver("unreleased").versions_for(Any).should eq(versions ["0.1.0+git.commit.#{git_commits(:unreleased)[0]}"])
    end

    it "read spec for release" do
      spec = resolver("library").spec(version "0.1.1")
      spec.original_version.should eq(version "0.1.1")
      spec.version.should eq(version "0.1.1")
    end

    it "read spec for commit" do
      version = version("0.2.0+git.commit.#{git_commits(:library)[0]}")
      spec = resolver("library").spec(version)
      spec.original_version.should eq(version "0.2.0")
      spec.version.should eq(version)
    end

    it "install" do
      library = resolver("library")

      library.install_sources(version("0.1.2"), install_path("library"))
      File.exists?(install_path("library", "src/library.cr")).should be_true
      File.exists?(install_path("library", "shard.yml")).should be_true
      Spec.from_file(install_path("library", "shard.yml")).version.should eq(version "0.1.2")

      Helpers.rm_rf(install_path("library"))
      library.install_sources(version("0.2.0"), install_path("library"))
      Spec.from_file(install_path("library", "shard.yml")).version.should eq(version "0.2.0")
    end

    it "installs into an empty directory and refuses one that holds entries" do
      library = resolver("library")
      Dir.mkdir_p(install_path("library"))

      library.install_sources(version("0.1.2"), install_path("library"))
      Spec.from_file(install_path("library", "shard.yml")).version.should eq(version "0.1.2")

      expect_raises(File::AlreadyExistsError) do
        library.install_sources(version("0.2.0"), install_path("library"))
      end
      Spec.from_file(install_path("library", "shard.yml")).version.should eq(version "0.1.2")
    end

    it "install commit" do
      library = resolver("library")
      version = version "0.2.0+git.commit.#{git_commits(:library)[0]}"
      library.install_sources(version, install_path("library"))
      Spec.from_file(install_path("library", "shard.yml")).version.should eq(version "0.2.0")
    end

    it "uses the same tree checksum in independent Git caches" do
      Shards.with_test_volume do
        first_cache = File.join(tmp_path, "tree-cache-one")
        second_cache = File.join(tmp_path, "tree-cache-two")

        begin
          target_version = version "0.2.0"

          Shards.cache_path = first_cache
          first_checksum = GitResolver.new("library", git_url("library")).checksum_for(target_version)

          Shards.cache_path = second_cache
          second_checksum = GitResolver.new("library", git_url("library")).checksum_for(target_version)

          first_checksum.should eq(second_checksum)
          first_checksum.should start_with("git-tree:")
        ensure
          Shards::Helpers.rm_rf(first_cache)
          Shards::Helpers.rm_rf(second_cache)
        end
      end
    end

    it "origin changed" do
      library = GitResolver.new("library", git_url("library"))
      library.install_sources(version("0.1.2"), install_path("library"))

      # Change the origin in the cache repo to https://github.com/foo/bar
      Dir.cd(library.local_path) do
        run "git remote set-url origin https://github.com/foo/bar"
      end
      #
      # All of these alternatives should not trigger origin as changed
      same_origins = [
        "https://github.com/foo/bar",
        "https://github.com:1234/foo/bar",
        "http://github.com/foo/bar",
        "ssh://github.com/foo/bar",
        "git://github.com/foo/bar",
        "rsync://github.com/foo/bar",
        "git@github.com:foo/bar",
        "bob@github.com:foo/bar",
        "github.com:foo/bar",
      ]

      same_origins.each do |origin|
        library.source = origin
        library.origin_changed?.should be_false
      end

      # These alternatives should all trigger origin as changed
      changed_origins = [
        "https://github.com/foo/bar2",
        "https://github.com/foos/bar",
        "https://githubz.com/foo/bar",
        "file:///github.com/foo/bar",
        "git@github.com:foo/bar2",
        "git@github2.com:foo/bar",
        "",
      ]

      changed_origins.each do |origin|
        library.source = origin
        library.origin_changed?.should be_true
      end
    end

    it "renders report version" do
      resolver("library").report_version(version "1.2.3").should eq("1.2.3")
      resolver("library").report_version(version "1.2.3+git.commit.654875c9dbfa8d72fba70d65fd548d51ffb85aff").should eq("1.2.3 at 654875c")
    end

    it "#matches_ref" do
      resolver = GitResolver.new("", "")
      resolver.matches_ref?(GitCommitRef.new("1234567890abcdef"), Shards::Version.new("0.1.0.+git.commit.1234567")).should be_true
      resolver.matches_ref?(GitCommitRef.new("1234567890abcdef"), Shards::Version.new("0.1.0.+git.commit.1234567890abcdef")).should be_true
      resolver.matches_ref?(GitCommitRef.new("1234567"), Shards::Version.new("0.1.0.+git.commit.1234567890abcdef")).should be_true
    end
  end
end
