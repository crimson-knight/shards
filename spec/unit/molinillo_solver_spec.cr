require "./spec_helper"
require "../../src/lock"
require "../../src/override"
require "../../src/molinillo_solver"

private def solve(requirement : String) : Array(Shards::Package)
  spec = Shards::Spec.from_yaml <<-YAML
    name: test
    version: 1.0.0
    dependencies:
      web:
        git: #{git_url("web")}
        version: #{requirement}
      tool:
        git: #{git_url("tool")}
        branch: master
    YAML
  Shards::MolinilloSolver.new(spec).solve.sort_by(&.name)
end

# The server moves tag v1.1.0 of "site" right after it listed its refs, and
# refuses the commit it listed.
private class MovingResolver < Shards::GitResolver
  # How the tag moves, one entry for each listing.
  property list_of_moves : Array(Proc(Nil)) = [] of Proc(Nil)

  # Whether the server still sends the tip of a branch.
  property? sends_branch_tips : Bool = false

  private def refs_on_server : Hash(String, String)
    refs = super
    list_of_moves.shift?.try(&.call)
    refs
  end

  private def fetch_into(path : String, fetch : String, ref : Shards::GitRef) : Nil
    return super if sends_branch_tips? && ref.is_a?(Shards::GitBranchRef)

    raise Shards::Error.new("not our ref")
  end

  private def read_manifests(list_of_versions : Array(Shards::Version), directory : String) : Nil
    raise Shards::Error.new("not our ref")
  end
end

# Makes v1.1.0 name a new commit, which needs the library "extra" too. With
# *forgets*, no branch or tag leads to the earlier commit.
private def move_release(*, forgets : Bool) : Nil
  extra = {git: git_url("extra"), version: "0.1.0"}
  create_shard "site", "1.1.0", {dependencies: {extra: extra}}
  Dir.cd(git_path("site")) do
    run "git add ."
    run "git commit --quiet --no-gpg-sign #{"--amend " if forgets}-m moved"
    run "git tag --no-sign --force v1.1.0"
  end
end

private def solve_site(site : Shards::GitResolver, requirement : Shards::Requirement = version_req("~> 1.0"), locks : Array(Shards::Package)? = nil) : Array(Shards::Package)
  spec = Shards::Spec.from_yaml("name: test\nversion: 1.0.0\n")
  spec.dependencies << Shards::Dependency.new("site", site, requirement)
  solver = Shards::MolinilloSolver.new(spec)
  solver.locks = locks
  solver.solve
end

private def lock_of(packages : Array(Shards::Package)) : String
  String.build { |io| Shards::Lock.write(packages, nil, io) }
end

module Shards
  describe MolinilloSolver, tags: %w[git] do
    describe "#solve" do
      before_each do
        create_git_repository "pg", "1.0.0"
        create_git_repository "tool", "0.1.0"
        create_git_repository "web"
        create_git_release "web", "1.0.0"
        create_git_release "web", "1.1.0", {dependencies: {pg: {git: git_url("pg"), version: "1.0.0"}}}
        create_git_release "web", "2.0.0"
      end

      it "picks the highest releases, those of a library's own dependencies too" do
        tip = git_commits("tool").first
        solve("~> 1.0").map { |package| {package.name, package.version.value} }.should eq([
          {"pg", "1.0.0"}, {"tool", "0.1.0+git.commit.#{tip}"}, {"web", "1.1.0"},
        ])
      end

      context "at the boundary of a single matching release" do
        it "has its files in the cache once it is solved" do
          web = solve("2.0.0").last
          File.rename(git_path("web"), git_path("gone"))
          web.resolver.read_spec(web.version).to_s.should contain("version: 2.0.0")
        end
      end

      describe "a server that moves a release while it is read, and refuses single commits" do
        before_each do
          create_git_repository "extra", "0.1.0"
          create_git_repository "site", "1.0.0", "1.1.0"
        end

        it "installs what was listed when the mirror still has it" do
          before = lock_of(solve_site(GitResolver.new("site", git_url("site"))))
          Helpers.rm_rf(Shards.cache_path)
          site = MovingResolver.new("site", git_url("site"))
          site.list_of_moves << -> { move_release(forgets: false) }
          packages = [] of Package
          warnings_of { packages = solve_site(site) }.size.should eq(1)
          lock_of(packages).should eq(before)
        end

        it "chooses again when the listed commit is gone, as a new run would" do
          site = MovingResolver.new("site", git_url("site"))
          site.list_of_moves << -> { move_release(forgets: true) }
          packages = [] of Package
          warnings_of { packages = solve_site(site) }.size.should eq(1)
          packages.map(&.name).sort!.should eq(["extra", "site"])
          chosen = lock_of(packages)
          Helpers.rm_rf(Shards.cache_path)
          lock_of(solve_site(GitResolver.new("site", git_url("site")))).should eq(chosen)
        end

        it "keeps a locked commit when only the tip of its branch is gone" do
          locked = version("1.0.0+git.commit.#{git_commits("site")[1]}")
          site = MovingResolver.new("site", git_url("site"))
          site.sends_branch_tips = true
          site.list_of_moves << -> { move_release(forgets: true) }
          packages = [] of Package
          warnings_of { packages = solve_site(site, GitBranchRef.new("master"), [Package.new("site", site, locked)]) }.size.should eq(1)
          packages.map { |package| {package.name, package.version} }.should eq([{"site", locked}])
        end
      end

      context "just past the boundary of the released versions" do
        it "names the requirement that no release meets" do
          expect_raises(Molinillo::VersionConflict(Dependency, Spec), "- `web (~> 2.1.0)` required by `shard.yml`") do
            solve("~> 2.1.0")
          end
        end
      end
    end
  end
end
