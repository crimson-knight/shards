require "./spec_helper"
require "../../src/override"
require "../../src/molinillo_solver"

private def solve(requirement)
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
          web.resolver.as(GitResolver).read_spec(web.version).to_s.should contain("version: 2.0.0")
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
