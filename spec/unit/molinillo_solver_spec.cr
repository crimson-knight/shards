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

# The server moves a tag of "site" right after it listed its refs, and
# refuses the commit it listed.
private class MovingResolver < Shards::GitResolver
  # How the tag moves, one entry for each listing.
  property list_of_moves : Array(Proc(Nil)) = [] of Proc(Nil)

  # Whether the server still sends the tip of a branch.
  property? sends_branch_tips : Bool = false

  # Whether the server still sends the shard.yml files of what it listed.
  property? sends_manifests : Bool = false

  # Called when the solver asks for what a requirement reads.
  property on_prefetch : Proc(Nil) = -> { }

  def prefetch(req : Shards::Requirement) : Nil
    on_prefetch.call
    super
  end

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
    return super if sends_manifests?

    raise Shards::Error.new("not our ref")
  end
end

# Remembers what the solver asks it to fetch at once with the others. Another
# fetch that may run beside this one gets its turn while this one is under way.
private class RecordingResolver < Shards::GitResolver
  getter list_of_requests : Array(Shards::Requirement) = [] of Shards::Requirement

  # Whether a fetch is under way.
  getter? busy : Bool = false

  # Called while a fetch is under way.
  property on_prefetch : Proc(Nil) = -> { Fiber.yield }

  # Whether a fetch of *neighbor* was under way when one of this library began.
  property neighbor : RecordingResolver?
  getter? overlaps : Bool = false

  def prefetch(req : Shards::Requirement) : Nil
    @overlaps ||= neighbor.try(&.busy?) || false
    @busy = true
    list_of_requests << req
    on_prefetch.call
    super
  ensure
    @busy = false
  end
end

# Makes the tag of *release* name a new commit, which needs the library "extra" too. With
# *forgets*, no branch or tag leads to the earlier commit.
private def move_release(*, forgets : Bool, release : String = "1.1.0") : Nil
  extra = {git: git_url("extra"), version: "0.1.0"}
  create_shard "site", release, {dependencies: {extra: extra}}
  Dir.cd(git_path("site")) do
    run "git add ."
    run "git commit --quiet --no-gpg-sign #{"--amend " if forgets}-m moved"
    run "git tag --no-sign --force v#{release}"
  end
end

private def solve_site(site : Shards::GitResolver, requirement : Shards::Requirement = version_req("~> 1.0"), locks : Array(Shards::Package)? = nil, *, others : Array(Shards::Dependency) = [] of Shards::Dependency) : Array(Shards::Package)
  spec = Shards::Spec.from_yaml("name: test\nversion: 1.0.0\n")
  spec.dependencies << Shards::Dependency.new(site.name, site, requirement)
  spec.dependencies.concat(others)
  solver = Shards::MolinilloSolver.new(spec)
  solver.locks = locks
  solver.solve
end

# Solves with *jobs* fetches at once, and fails when that takes 30 seconds.
private def solve_in_time(jobs : Int32, list_of_libraries : Array(RecordingResolver)) : Array(Shards::Package)
  jobs_before = Shards.jobs
  Shards.jobs = jobs
  answers = Channel(Array(Shards::Package) | Exception).new(1)
  others = list_of_libraries.skip(1).map { |library| Shards::Dependency.new(library.name, library, Shards::Any) }
  spawn do
    answers.send(solve_site(list_of_libraries.first, Shards::Any, others: others))
  rescue ex
    answers.send(ex)
  end
  begin
    select
    when answer = answers.receive
      answer.is_a?(Exception) ? raise(answer) : answer
    when timeout(30.seconds)
      fail "no answer with --jobs=#{jobs}"
    end
  ensure
    Shards.jobs = jobs_before
  end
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

        it "forgets every earlier choice when the commit is gone only once its files are fetched" do
          site = MovingResolver.new("site", git_url("site"))
          site.sends_manifests = true
          create_git_release "site", "1.2.0", {dependencies: {extra: {path: git_path("extra")}}}
          site.list_of_moves << -> { move_release(forgets: true, release: "1.2.0") }
          packages = [] of Package
          warnings_of { packages = solve_site(site) }.size.should eq(1)
          packages.map { |package| {package.name, package.version.value, package.resolver.class} }.sort_by!(&.first).should eq([
            {"extra", "0.1.0", GitResolver}, {"site", "1.2.0", MovingResolver},
          ])
        end

        it "lets the other fetches end before it chooses again" do
          list_of_answers = [] of Bool
          second_choice = Channel(Nil).new(2)
          tool = RecordingResolver.new("tool", git_url("tool"))
          # Under way until "site" is read again, or until that did not happen.
          tool.on_prefetch = -> do
            select
            when second_choice.receive
            when timeout(500.milliseconds)
            end
          end
          site = MovingResolver.new("site", git_url("site"))
          site.list_of_moves << -> { move_release(forgets: true) }
          site.on_prefetch = -> do
            list_of_answers << tool.busy?
            second_choice.send(nil) if list_of_answers.size == 2
          end
          warnings_of { solve_site(site, others: [Dependency.new("tool", tool, Any)]) }.size.should eq(1)
          list_of_answers[1].should be_false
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

      it "fetches at once what the requirements read, then the chosen files" do
        web = RecordingResolver.new("web", git_url("web"))
        requirement = version_req("~> 1.0")
        solve_site(RecordingResolver.new("tool", git_url("tool")), Any, others: [Dependency.new("web", web, requirement)])
        web.list_of_requests.should eq([requirement, version("1.1.0")])
      end

      it "fetches at once only the chosen files with a single job" do
        web = RecordingResolver.new("web", git_url("web"))
        jobs = Shards.jobs
        Shards.jobs = 1
        begin
          solve_site(RecordingResolver.new("tool", git_url("tool")), Any, others: [Dependency.new("web", web, version_req("~> 1.0"))])
        ensure
          Shards.jobs = jobs
        end
        web.list_of_requests.should eq([version("1.1.0")])
      end

      it "stops with the reason when another install keeps the cache of a locked commit" do
        locked = version("1.0.0+git.commit.#{git_commits("web")[2]}")
        web = GitResolver.new("web", git_url("web"))
        web.wait = -> { }
        Dir.mkdir_p(File.dirname(web.local_path))
        File.open("#{web.local_path}.lock", "a") do |held|
          held.flock_exclusive
          error = expect_raises(CacheUnavailable) { solve_site(web, Any, [Package.new("web", web, locked)]) }
          error.message.should eq(%(Could not write the repository cache for "web": another Minecart still held #{web.local_path}.lock after 599.5 s. Please run the command again when it is done.))
        end
      end

      it "raises an error only when every other fetch has ended" do
        web = RecordingResolver.new("web", git_url("web"))
        tool = RecordingResolver.new("tool", git_url("tool"))
        web.on_prefetch = -> { raise Error.new("web is out of reach") }
        error = expect_raises(Error) { solve_in_time(2, [web, tool]) }
        error.message.should eq("web is out of reach")
        tool.list_of_requests.should eq([Any])
        tool.busy?.should be_false
      end

      it "names the library that failed rather than choosing again for one that changed" do
        web = RecordingResolver.new("web", git_url("web"))
        tool = RecordingResolver.new("tool", git_url("tool"))
        web.on_prefetch = -> { raise RepositoryChanged.new("web", web.source) }
        tool.on_prefetch = -> { raise Error.new("tool is out of reach") }
        error = expect_raises(Error) { solve_in_time(2, [web, tool]) }
        error.message.should eq("tool is out of reach")
        web.list_of_requests.size.should eq(1)
      end

      it "fetches one after the other what two entries of the same library read" do
        web = RecordingResolver.new("web", git_url("web"))
        web.neighbor = web
        requirement = version_req("~> 1.0")
        spec = Shards::Spec.from_yaml("name: test\nversion: 1.0.0\n")
        spec.dependencies << Dependency.new("web", web, requirement)
        spec.development_dependencies << Dependency.new("web", web, version_req("~> 1.1"))
        solver = MolinilloSolver.new(spec)
        solver.prepare(development: true)
        solver.solve.map { |package| {package.name, package.version.value} }.sort!.should eq([{"pg", "1.0.0"}, {"web", "1.1.0"}])
        web.list_of_requests.should eq([requirement, version_req("~> 1.1"), version("1.1.0")])
        web.overlaps?.should be_false
      end

      it "gives both entries of a library in `shard.yml` one resolver" do
        text = "name: test\nversion: 1.0.0\n" + {"dependencies", "development_dependencies"}.join { |kind| "#{kind}:\n  web:\n    git: #{git_url("web")}\n" }
        spec = Shards::Spec.from_yaml(text)
        spec.dependencies.first.resolver.should be(spec.development_dependencies.first.resolver)
      end

      context "at the boundary of two jobs" do
        it "fetches one library, and two at the same time, with 2 and the largest number" do
          {2, Int32::MAX}.each do |jobs|
            Helpers.rm_rf(Shards.cache_path)
            solve_in_time(jobs, [RecordingResolver.new("web", git_url("web"))]).map(&.name).sort!.should eq(["web"])
            web = RecordingResolver.new("web", git_url("web"))
            tool = RecordingResolver.new("tool", git_url("tool"))
            tool.neighbor = web
            solve_in_time(jobs, [web, tool]).map(&.name).sort!.should eq(["tool", "web"])
            tool.overlaps?.should be_true, jobs.to_s
          end
        end
      end

      context "just past the boundary of two jobs" do
        it "fetches one library, and two one after the other, with 1, 0 and -1" do
          {1, 0, -1}.each do |jobs|
            Helpers.rm_rf(Shards.cache_path)
            solve_in_time(jobs, [RecordingResolver.new("web", git_url("web"))]).map(&.name).sort!.should eq(["web"])
            Helpers.rm_rf(Shards.cache_path)
            web = RecordingResolver.new("web", git_url("web"))
            tool = RecordingResolver.new("tool", git_url("tool"))
            web.neighbor = tool
            tool.neighbor = web
            solve_in_time(jobs, [web, tool]).map(&.name).sort!.should eq(["tool", "web"])
            {web.list_of_requests, tool.list_of_requests}.map(&.size).should eq({1, 1}), jobs.to_s
            (web.overlaps? || tool.overlaps?).should be_false, jobs.to_s
          end
        end
      end

      context "just past the boundary of the released versions" do
        it "names the requirement that no release meets" do
          error = expect_raises(Molinillo::VersionConflict(Dependency, Spec)) { solve("~> 2.1.0") }
          error.message.should eq("Unable to satisfy the following requirements:\n\n- `web (~> 2.1.0)` required by `shard.yml`")
        end
      end
    end
  end
end
