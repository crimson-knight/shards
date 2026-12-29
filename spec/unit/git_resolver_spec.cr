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

private def with_a_complete_mirror(library : Shards::GitResolver) : Nil
  run "git clone --quiet --mirror -- #{Process.quote(library.source)} #{Process.quote(library.local_path)}"
  File.write(File.join(library.local_path, "published-first"), "")
end

# What an install finds that runs `command` while it waits for the cache.
private def with_a_change_while_waiting(library : Shards::GitResolver, change : Proc(Nil), & : ->) : Nil
  with_held_cache(library) do |held|
    library.wait = -> do
      change.call
      held.flock_unlock
    end
    yield
  end
end

private def name_as_origin(library : Shards::GitResolver, source : String) : Nil
  Dir.cd(library.local_path) { run "git config -- remote.origin.url #{Process.quote(source)}" }
end

private def origin_of(library : Shards::GitResolver) : String
  Dir.cd(library.local_path) { run("git config --get remote.origin.url") }.strip
end

private def published_first?(library : Shards::GitResolver) : Bool
  File.exists?(File.join(library.local_path, "published-first"))
end

private def shallow?(library : Shards::GitResolver) : Bool
  Dir.cd(library.local_path) { run("git rev-parse --is-shallow-repository") }.strip == "true"
end

# Holds the lock of the library's cache, as another install does.
private def with_held_cache(library : Shards::GitResolver, & : File ->) : Nil
  Dir.mkdir_p(File.dirname(library.local_path))
  File.open("#{library.local_path}.lock", "a") do |held|
    held.flock_exclusive
    yield held
  end
end

# An older Minecart, which writes to the cache without its lock.
private class LocklessResolver < Shards::GitResolver
  private def take_cache_lock : File | String
    File.open(File::NULL, "a")
  end
end

# Another install publishes the cache while this one builds its own.
private class OvertakenResolver < Shards::GitResolver
  # Whether the other one publishes a complete mirror, or release 0.1.0 alone.
  property? complete : Bool = false

  private def create_repository(path : String) : Nil
    super
    return if Dir.exists?(local_path)
    return with_a_complete_mirror(self) if complete?

    LocklessResolver.new(name, source).tree_hash_for(Shards::Version.new("0.1.0"))
  end

  private def mirror_repository(destination : String) : Nil
    super
    with_a_complete_mirror(self) unless Dir.exists?(local_path)
  end
end

# Another install publishes a complete mirror after this one looked at the
# empty cache, and before it holds the cache's lock.
private class LateResolver < Shards::GitResolver
  private def take_cache_lock : File | String
    with_a_complete_mirror(self) unless Dir.exists?(local_path)
    super
  end
end

# Every fetch of single commits is refused.
private class RefusedResolver < Shards::GitResolver
  # Called when the server has refused one, while this install holds the lock.
  property on_refusal : Proc(Nil) = -> { }

  private def fetch_into(path : String, fetch : String, ref : Shards::GitRef) : Nil
    on_refusal.call
    raise Shards::Error.new("not our ref")
  end
end

# The lock of the cache can be had, but its folder is protected.
private class ProtectedFolderResolver < Shards::GitResolver
  getter list_of_refused_folders : Array(String) = [] of String

  private def fetch_into(path : String, fetch : String, ref : Shards::GitRef) : Nil
    list_of_refused_folders << path
    raise File::AccessDeniedError.new("Unable to create directory: '#{path.inspect_unquoted}'", file: path)
  end
end

private REFUSED = "Could not fetch only the chosen commit for library from localhost. Falling back to a full mirror."

# What stops an install when another one never gives the cache back.
private def held_message(library : Shards::GitResolver) : String
  %(Could not write the repository cache for "library": another Minecart still held #{library.local_path}.lock after 599.5 s. Please run the command again when it is done.)
end

# Counts the files that arrive with the candidates' commits.
private class CountingResolver < Shards::GitResolver
  getter files : UInt32 = 0_u32

  private def blob_texts(list_of_blobs : Array(String), directory : String) : Hash(String, String)
    list_of_objects = Dir.cd(directory) { ::run "git cat-file --batch-all-objects --batch-check" }
    @files = list_of_objects.lines.count(&.includes?(" blob ")).to_u32
    super
  end
end

private def run_in_library(command : String) : String
  Dir.cd(git_path("library")) { run command }
end

# The id of a new commit in "library" that no branch or tag leads to.
private def commit_beside_every_branch : String
  tree = run_in_library("git log -n 1 --format=%T").strip
  run_in_library("git commit-tree -m aside #{tree}").strip
end

# Lists the refs of "library", runs *command* on the server, and lets another
# program make a mirror of what the server has then.
private def list_change_and_mirror(command : String, & : Shards::GitResolver ->) : Nil
  library = resolver("library")
  library.available_releases
  run_in_library(command)
  resolver("library").update_local_cache
  yield library
end

private def changed_message : String
  %(The repository of "library" at #{git_url("library")} changed while Minecart was reading it. Please run the command again.)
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

      it "fetches the files of a chosen version whose spec was read before" do
        library = resolver("library")
        library.prefetch(Any)
        library.prefetch(version("0.2.0"))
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
        it "names the library that has no cache" do
          Shards.local = true
          begin
            expect_raises(Error, %(Missing repository cache for "library". Please run without --local to fetch it.)) { resolver("library").prefetch(Any) }
          ensure
            Shards.local = false
          end
        end

        it "reads nothing from the cache of another repository, and leaves it there" do
          library = resolver("library")
          library.update_local_cache
          Dir.cd(library.local_path) { run "git remote set-url origin https://example.com/other" }
          Shards.local = true
          begin
            expect_raises(Error, %(Missing repository cache for "library". Please run without --local to fetch it.)) { resolver("library").prefetch(Any) }
          ensure
            Shards.local = false
          end
          Dir.exists?(library.local_path).should be_true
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

    describe "#commit_sha1_at" do
      it "reads a tag in a filled cache while the server is out of reach" do
        resolver("library").update_local_cache
        File.rename(git_path("library"), git_path("gone"))
        chosen = Dir.cd(git_path("gone")) { run("git rev-parse v0.1.0") }.strip
        resolver("library").commit_sha1_at(GitTagRef.new("v0.1.0")).should eq(chosen)
      end

      context "at the boundary of a first listing" do
        it "keeps to the listing after another install moved the tag in the cache" do
          library = resolver("library")
          library.tree_hash_for(version("0.1.0"))
          library.tree_hash_for(version("0.2.0"))
          Dir.cd(library.local_path) { run "git tag --no-sign --force v0.1.0 v0.2.0" }
          library.commit_sha1_at(GitTagRef.new("v0.1.0")).should eq(git_commits("library")[3])
          resolver("library").commit_sha1_at(GitTagRef.new("v0.1.0")).should eq(git_commits("library").first)
        end
      end

      context "just past the boundary of the cached tags" do
        it "fails for a tag that only the server has" do
          resolver("library").tree_hash_for(version("0.1.0"))
          tag = Process.quote("refs/tags/v0.2.0")
          error = expect_raises(Error) { resolver("library").commit_sha1_at(GitTagRef.new("v0.2.0")) }
          error.message.should eq("Failed git log -n 1 --pretty=%H --end-of-options #{tag} --.\nfatal: bad revision 'refs/tags/v0.2.0'\n")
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
          # Each system says in its own words that a file stands there.
          words_of_the_system = expect_raises(File::Error) { Dir.mkdir(blocked) }.message
          reason = "no lock on #{library.local_path}.lock: #{words_of_the_system}"
          error = expect_raises(CacheUnavailable) { library.tree_hash_for(version("0.1.0")) }
          error.message.should eq(%(Could not write the repository cache for "library": #{reason}))
        ensure
          File.delete(blocked)
        end
      end

      it "names the library when its lock can be had and the folder is protected" do
        library = ProtectedFolderResolver.new("library", git_url("library"))
        error = expect_raises(CacheUnavailable) { library.tree_hash_for(version("0.1.0")) }
        folder = library.list_of_refused_folders.first
        error.message.should eq(%(Could not write the repository cache for "library": Unable to create directory: '#{folder.inspect_unquoted}'))
        Dir.children(File.dirname(library.local_path)).select(&.starts_with?("minecart-mirror")).should be_empty
      end
    end

    describe "a cache that another process is adding to" do
      it "adds its commit to the cache that another install published first" do
        library = OvertakenResolver.new("library", git_url("library"))
        library.tree_hash_for(version("0.2.0")).should eq(resolver("library").tree_hash_for(version("0.2.0")))
        File.read_lines(File.join(library.local_path, "shallow")).size.should eq(2)
      end

      it "keeps the complete mirror that another install published first" do
        library = OvertakenResolver.new("library", git_url("library"))
        library.complete = true
        library.tree_hash_for(version("0.2.0")).size.should eq(40)
        published_first?(library).should be_true
        shallow?(library).should be_false

        Helpers.rm_rf(library.local_path)
        library = OvertakenResolver.new("library", git_url("library"))
        library.update_local_cache
        published_first?(library).should be_true
        place = File.basename(library.local_path)
        Dir.children(File.dirname(library.local_path)).sort!.should eq([place, "#{place}.lock"])
      end

      it "looks again once it holds the lock, and refreshes the mirror it finds" do
        chosen = git_commits("library")[2]
        {chosen, chosen[0...39]}.each do |digits|
          library = LateResolver.new("library", git_url("library"))
          Helpers.rm_rf(library.local_path)
          library.latest_version_for_ref(commit(digits)).should eq(version("0.1.1+git.commit.#{chosen}"))
          published_first?(library).should be_true, digits
          shallow?(library).should be_false, digits
        end
      end

      it "keeps the mirror that another install put in the place of a foreign cache while it waited" do
        {nil, version("0.2.0")}.each do |locked|
          resolver("library").update_local_cache
          library = resolver("library")
          library.use_locked_version(locked) if locked
          name_as_origin(library, git_url("empty"))
          repaired = -> do
            Helpers.rm_rf(library.local_path)
            with_a_complete_mirror(library)
          end
          with_a_change_while_waiting(library, repaired) do
            library.tree_hash_for(version("0.2.0")).size.should eq(40)
          end
          published_first?(library).should be_true, locked.inspect
          origin_of(library).should eq(library.source)
          Helpers.rm_rf(library.local_path)
        end
      end

      it "replaces a cache that became another repository's while it waited" do
        {nil, version("0.2.0")}.each do |locked|
          resolver("library").update_local_cache
          library = resolver("library")
          library.use_locked_version(locked) if locked
          Dir.cd(library.local_path) { run "git update-ref -d refs/tags/v0.2.0" }
          spoiled = -> { name_as_origin(library, git_url("empty")) }
          with_a_change_while_waiting(library, spoiled) do
            warnings_of { library.tree_hash_for(version("0.2.0")).size.should eq(40) }.should be_empty
          end
          origin_of(library).should eq(library.source)
          shallow?(library).should be_true
          Helpers.rm_rf(library.local_path)
        end
      end

      it "gives the mirror of the first of two refused installs to the second, which waited" do
        resolver("library").tree_hash_for(version("0.0.1"))
        first = RefusedResolver.new("library", git_url("library"))
        second = RefusedResolver.new("library", git_url("library"))
        waits = Channel(Nil).new
        first_ends = Channel(Nil).new(1)
        second_ends = Channel(String).new(1)
        second.wait = -> do
          waits.send(nil)
          first_ends.receive
        end
        first.on_refusal = -> do
          spawn { second_ends.send(second.tree_hash_for(version("0.1.0"))) }
          waits.receive
        end
        warnings_of do
          first.tree_hash_for(version("0.2.0")).size.should eq(40)
          File.write(File.join(first.local_path, "published-first"), "")
          first_ends.send(nil)
          second_ends.receive.size.should eq(40)
        end.should eq([REFUSED])
        published_first?(first).should be_true
        shallow?(first).should be_false
        Dir.cd(first.local_path) { run "git fsck --no-progress" }
        place = File.basename(first.local_path)
        Dir.children(File.dirname(first.local_path)).sort!.should eq([place, "#{place}.lock"])
      end

      it "takes the lock file of a stopped install without waiting" do
        library = resolver("library")
        library.wait = -> { raise "nobody holds the lock" }
        with_held_cache(library) { }
        library.tree_hash_for(version("0.2.0")).size.should eq(40)
      end
    end

    describe "#wait=" do
      it "is called between two tries while another install holds the cache" do
        library = resolver("library")
        with_held_cache(library) do |held|
          waits = 0_u16
          library.wait = -> do
            waits += 1
            Dir.exists?(library.local_path).should be_false
            held.flock_unlock if waits == 3
          end
          library.tree_hash_for(version("0.2.0")).size.should eq(40)
          waits.should eq(3)
        end
      end

      it "says on the second try, and only once, that another install holds the cache" do
        {1_u8, 5_u8}.each do |last_wait|
          library = resolver("library")
          with_held_cache(library) do |held|
            waits = 0_u8
            library.wait = -> do
              waits += 1
              held.flock_unlock if waits == last_wait
            end
            infos = messages_of(:info) { library.latest_version_for_ref(branch("master")) }
            infos.count("Waiting for another Minecart that is fetching library").should eq(1)
          end
          Helpers.rm_rf(library.local_path)
        end
      end

      context "at the boundary of the last try" do
        it "takes the lock of the cache on try 1200" do
          library = resolver("library")
          with_held_cache(library) do |held|
            waits = 0_u16
            library.wait = -> do
              waits += 1
              held.flock_unlock if waits == 1199
            end
            warnings_of { library.tree_hash_for(version("0.2.0")) }.should be_empty
            waits.should eq(1199)
          end
        end

        it "adds the commit on try 120 for shallow.lock" do
          library = resolver("library")
          library.tree_hash_for(version("0.1.0"))
          lock = File.join(library.local_path, "shallow.lock")
          File.write(lock, "")
          waits = 0_u8
          library.wait = -> do
            waits += 1
            File.delete(lock) if waits == 119
          end
          warnings_of { library.tree_hash_for(version("0.2.0")) }.should be_empty
          waits.should eq(119)
          File.read_lines(File.join(library.local_path, "shallow")).size.should eq(2)
        end
      end

      context "just past the boundary of the last try" do
        it "stops, writes nothing, and names the library, the lock and the time waited" do
          library = resolver("library")
          with_held_cache(library) do
            waits = 0_u16
            library.wait = -> { waits += 1; nil }
            error = expect_raises(CacheUnavailable) { library.tree_hash_for(version("0.2.0")) }
            error.message.should eq(held_message(library))
            waits.should eq(1199)
          end
          Dir.children(File.dirname(library.local_path)).should eq(["#{File.basename(library.local_path)}.lock"])
        end

        it "uses the commit that the other install published on the last wait, and leaves its mirror alone" do
          chosen = git_commits("library").first
          {"release", chosen, chosen[0...39]}.each do |wanted|
            library = resolver("library")
            with_held_cache(library) do
              waits = 0_u16
              library.wait = -> do
                waits += 1
                with_a_complete_mirror(library) if waits == 1199
              end
              messages = warnings_of do
                if wanted == "release"
                  library.tree_hash_for(version("0.2.0")).size.should eq(40)
                else
                  library.latest_version_for_ref(commit(wanted)).should eq(version("0.2.0+git.commit.#{chosen}"))
                end
              end
              messages.should be_empty
              waits.should eq(1199)
            end
            published_first?(library).should be_true, wanted
            shallow?(library).should be_false, wanted
            Helpers.rm_rf(library.local_path)
          end
        end

        it "says why, and blames no other Minecart, when the file system cannot lock" do
          library = resolver("library")
          with_held_cache(library) do
            library.wait = Proc(Nil).new { raise IO::Error.new("Operation not supported") }
            error = expect_raises(CacheUnavailable) { library.tree_hash_for(version("0.2.0")) }
            error.message.should eq(%(Could not write the repository cache for "library": no lock on #{library.local_path}.lock: Operation not supported))
            Dir.exists?(library.local_path).should be_false

            with_a_complete_mirror(library)
            library = resolver("library")
            library.wait = Proc(Nil).new { raise IO::Error.new("Operation not supported") }
            library.tree_hash_for(version("0.2.0")).size.should eq(40)
          end
        end

        it "takes the lock for a later commit once it is free again" do
          library = resolver("library")
          with_held_cache(library) do
            library.wait = -> { }
            error = expect_raises(CacheUnavailable) { library.tree_hash_for(version("0.1.0")) }
            error.message.should eq(held_message(library))
          end
          library.wait = -> { raise "nobody holds the lock" }
          library.tree_hash_for(version("0.2.0")).size.should eq(40)
        end

        it "never promises every commit without the lock" do
          library = resolver("library")
          with_a_complete_mirror(library)
          with_held_cache(library) do
            library.wait = -> { }
            error = expect_raises(CacheUnavailable) { library.update_local_cache }
            error.message.should eq(held_message(library))
          end
        end

        it "takes a full mirror when shallow.lock stays, as after a crash" do
          library = resolver("library")
          library.tree_hash_for(version("0.1.0"))
          File.write(File.join(library.local_path, "shallow.lock"), "")
          waits = 0_u8
          library.wait = -> { waits += 1; nil }
          warnings_of { library.tree_hash_for(version("0.2.0")) }.should eq([REFUSED])
          waits.should eq(119)
          shallow?(library).should be_false
        end
      end
    end

    describe "#update_local_cache" do
      it "brings every commit without a lock, so that any tag can be read" do
        library = resolver("library")
        library.update_local_cache
        shallow?(library).should be_false
        library.commit_sha1_at(GitTagRef.new("v0.0.1")).should eq(git_commits("library")[4])
      end

      context "at the boundary of a cache with one commit" do
        it "replaces it by a complete mirror" do
          library = resolver("library")
          library.tree_hash_for(version("0.2.0"))
          shallow?(library).should be_true
          library.update_local_cache
          shallow?(library).should be_false
        end
      end

      context "just past the boundary of the first call" do
        it "asks the server once in a run" do
          library = resolver("library")
          library.update_local_cache
          File.rename(git_path("library"), git_path("gone"))
          library.update_local_cache
          library.tree_hash_for(version("0.1.0")).size.should eq(40)
          error = expect_raises(Shards::Error) { resolver("library").update_local_cache }
          error.message.to_s.lines.first.should eq("Failed to update #{git_url("library")}: Failed git fetch --all --quiet --force.")
        end
      end
    end

    describe "a release that the server moved after it was listed, with a mirror of another program" do
      it "asks for a new choice the first time, and stops the second time" do
        create_git_release "library", "0.3.0"
        library = resolver("library")

        errors = Array.new(2) do |move|
          Helpers.rm_rf(library.local_path)
          library.available_releases.should contain(version("0.3.0"))
          Dir.cd(git_path("library")) do
            run "git commit --quiet --no-gpg-sign --amend -m moved-#{move}"
            run "git tag --no-sign --force v0.3.0"
          end
          resolver("library").update_local_cache
          expect_raises(Shards::Error) { library.read_spec(version("0.3.0")) }
        end

        errors.map(&.class).should eq([RepositoryChanged, CacheUnavailable])
        errors.map(&.message).should eq([
          changed_message,
          "The repository of \"library\" at #{git_url("library")} changed twice while Minecart was reading it. Please run the command again.",
        ])
      end
    end

    describe "a ref that the server changed after it was listed, with a mirror of another program" do
      it "asks for a new choice when a branch lost the listed commit" do
        create_git_commit "library", "tip"
        list_change_and_mirror("git commit --quiet --no-gpg-sign --allow-empty --amend -m moved") do |library|
          expect_raises(RepositoryChanged) { library.read_spec(version("0.2.0")) }.message.should eq(changed_message)
        end
      end

      it "asks for a new choice when a tag beside every branch lost the listed commit" do
        run_in_library("git tag --no-sign v0.3.0 #{commit_beside_every_branch}")
        list_change_and_mirror("git tag --no-sign --force v0.3.0 HEAD") do |library|
          expect_raises(RepositoryChanged) { library.read_spec(version("0.2.0")) }.message.should eq(changed_message)
        end
      end

      it "goes on when a closed pull request lost its commit" do
        run_in_library("git update-ref refs/pull/1/head #{commit_beside_every_branch}")
        list_change_and_mirror("git update-ref -d refs/pull/1/head") do |library|
          library.read_spec(version("0.2.0")).to_s.should contain("version: 0.2.0")
        end
      end
    end

    describe "a lock that is set, or given back," do
      it "reads a moved release again once the lock is given back" do
        library = resolver("library")
        library.versions_for(Any).size.should eq(5)
        create_shard "library", "0.2.0", {description: "moved"}
        create_git_commit "library", "moved"
        run_in_library("git tag --no-sign --force v0.2.0")
        library.use_locked_version(version("0.1.0")).call
        library.versions_for(Any)
        library.read_spec(version("0.2.0")).to_s.should contain("description: moved")
      end

      it "lists a tag that another install adds to the cache" do
        library = resolver("library")
        library.update_local_cache
        library.use_locked_version(version("0.1.0"))
        library.available_releases.should_not contain(version("0.3.0"))
        run "git -C #{Process.quote(library.local_path)} tag --no-sign v0.3.0 v0.2.0"
        library.available_releases.should contain(version("0.3.0"))
      end
    end

    describe "the files that arrive while versions are compared" do
      it "are the shard.yml files alone when the server leaves the others out" do
        Dir.cd(git_path("library")) { run "git config uploadpack.allowFilter true" }
        library = CountingResolver.new("library", git_url("library"))
        library.versions_for(Any).size.should eq(5)
        library.files.should eq(5)
      end

      it "are all files of every candidate when the server ignores the filter, with the same answer" do
        create_file "library", "src/large.cr", "# not a shard.yml"
        create_git_release "library", "0.3.0"
        library = CountingResolver.new("library", git_url("library"))
        library.versions_for(Any).size.should eq(6)
        library.files.should be > 6
        library.read_spec(version("0.1.1")).to_s.should contain("version: 0.1.1")
        Dir.exists?(library.local_path).should be_false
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
