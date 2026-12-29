require "spec"
require "../../src/resolvers/git_fetch"

private alias Fetch = Shards::GitFetch

# One combination of everything the decision depends on.
private record Facts, wanted : Fetch::Wanted, cache : Fetch::Cache, locked : Bool, offline : Bool, refused : Bool do
  def step : Fetch::Step
    Fetch.new(wanted, cache, locked: locked, offline: offline, refused: refused).step
  end
end

private def every_combination : Array(Facts)
  list_of_facts = [] of Facts
  Fetch::Wanted.values.each do |wanted|
    Fetch::Cache.values.each do |cache|
      {true, false}.each do |locked|
        {true, false}.each do |offline|
          {true, false}.each { |refused| list_of_facts << Facts.new(wanted, cache, locked, offline, refused) }
        end
      end
    end
  end
  list_of_facts
end

# A promise to the person who runs the install: when it applies, and the steps
# that keep it.
private record Rule, promise : String, applies : Proc(Facts, Bool), list_of_steps : Array(Fetch::Step)

private ANY_MIRROR = [Fetch::Step::RefreshMirror, Fetch::Step::CloneMirror]
private RULES      = [
  Rule.new("--local never reaches the server",
    ->(facts : Facts) { facts.offline },
    [Fetch::Step::UseCache, Fetch::Step::ReportMissingCache]),
  Rule.new("--local reports a locked commit that the cache lacks, and only that",
    ->(facts : Facts) { facts.offline && facts.locked && !facts.cache.holding? },
    [Fetch::Step::ReportMissingCache]),
  Rule.new("--local reads whatever else the cache has",
    ->(facts : Facts) { facts.offline && (!facts.locked || facts.cache.holding?) },
    [Fetch::Step::UseCache]),
  Rule.new("a complete mirror is never cloned again and never cut down",
    ->(facts : Facts) { facts.cache.complete? },
    Fetch::Step.values - [Fetch::Step::CloneMirror, Fetch::Step::FetchCommit]),
  Rule.new("only a complete mirror is refreshed or given history",
    ->(facts : Facts) { !facts.cache.complete? },
    Fetch::Step.values - [Fetch::Step::RefreshMirror, Fetch::Step::FetchCommitWithHistory]),
  Rule.new("a refusing server or an abbreviated commit takes the full mirror",
    ->(facts : Facts) { !facts.offline && (facts.refused || facts.wanted.short_commit?) },
    ANY_MIRROR),
  Rule.new("a server that accepts small fetches and a whole commit never cost a new mirror",
    ->(facts : Facts) { !facts.refused && !facts.wanted.short_commit? },
    Fetch::Step.values - [Fetch::Step::CloneMirror]),
  Rule.new("without a lock, a complete mirror is brought up to date first",
    ->(facts : Facts) { !facts.offline && !facts.locked && facts.cache.complete? },
    [Fetch::Step::RefreshMirror]),
  Rule.new("without a lock or a mirror, choosing a version costs only the list of refs",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.locked && !facts.cache.complete? && facts.wanted.refs? },
    [Fetch::Step::ListRefs]),
  Rule.new("a commit that the cache already holds is not downloaded again",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.cache.shallow_holding? && !facts.wanted.short_commit? && !facts.wanted.refs? },
    [Fetch::Step::UseCache, Fetch::Step::CompareTag]),
  Rule.new("only a locked tag is compared with the server",
    ->(facts : Facts) { !(facts.locked && facts.wanted.tag?) },
    Fetch::Step.values - [Fetch::Step::CompareTag]),
  Rule.new("a cached locked tag is compared with the server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.cache.holding? && facts.wanted.tag? },
    [Fetch::Step::CompareTag]),
  Rule.new("a cached locked commit needs no server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.cache.holding? && !facts.wanted.tag? && !facts.wanted.short_commit? },
    [Fetch::Step::UseCache]),
  Rule.new("a missing commit is fetched, with its history only into a complete mirror",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.cache.holding? && !facts.wanted.short_commit? && (facts.locked || !(facts.wanted.refs? || facts.cache.complete?)) },
    [Fetch::Step::FetchCommit, Fetch::Step::FetchCommitWithHistory]),
]

private def broken_promises(facts : Facts, step : Fetch::Step) : Array(String)
  RULES.select { |rule| rule.applies.call(facts) && !rule.list_of_steps.includes?(step) }.map(&.promise)
end

# Follows one library to the end of its fetch on a model cache.
private record Outcome, list_of_steps : Array(Fetch::Step), warnings : UInt8, complete : Bool, answered : Bool

private def follow(facts : Facts, server_accepts : Bool) : Outcome
  list_of_steps = [] of Fetch::Step
  complete = facts.cache.complete?
  warnings = 0_u8
  loop do
    step = facts.step
    list_of_steps << step
    small_fetch = step.compare_tag? || step.fetch_commit? || step.fetch_commit_with_history?
    if small_fetch && !server_accepts
      warnings += 1
      # The resolver then asks for a mirror, whatever was wanted.
      facts = facts.copy_with(wanted: Fetch::Wanted::Refs, refused: true)
      raise "no end: #{list_of_steps}" if list_of_steps.size > 3
      next
    end
    complete = true if step.clone_mirror?
    complete = false if step.fetch_commit?
    return Outcome.new(list_of_steps, warnings, complete, answered: !step.report_missing_cache?)
  end
end

describe Shards::GitFetch do
  describe "#step" do
    it "fetches the chosen commit alone when neither lock nor cache has it" do
      Facts.new(:tag, :missing, locked: false, offline: false, refused: false).step.should eq(Fetch::Step::FetchCommit)
    end

    it "keeps every promise in every combination, and the promises leave one step each" do
      list_of_facts = every_combination
      list_of_facts.size.should eq(200)
      list_of_facts.each do |facts|
        broken_promises(facts, facts.step).should eq([] of String), facts.to_s
        Fetch::Step.values.select { |step| broken_promises(facts, step).empty? }.should eq([facts.step]), facts.to_s
      end
    end

    it "names the promise that a broken decision breaks" do
      first_install = Facts.new(:tag, :missing, locked: false, offline: false, refused: false)
      broken_promises(first_install, Fetch::Step::CloneMirror).should contain("a server that accepts small fetches and a whole commit never cost a new mirror")
    end

    it "ends every run with an answer, at most one warning and a mirror left complete" do
      every_combination.reject(&.refused).each do |facts|
        {true, false}.each do |server_accepts|
          outcome = follow(facts, server_accepts)
          outcome.list_of_steps.size.should be <= 2, facts.to_s
          outcome.warnings.should eq(outcome.list_of_steps.size - 1), facts.to_s
          outcome.complete.should be_true, facts.to_s if facts.cache.complete?
          outcome.warnings.should eq(0), facts.to_s if server_accepts || facts.offline
          unless outcome.answered
            {facts.locked, facts.offline, facts.cache.holding?}.should eq({true, true, false})
          end
        end
      end
    end

    context "at the boundary of a whole commit id" do
      it "fetches that commit alone" do
        Facts.new(:full_commit, :shallow, locked: false, offline: false, refused: false).step.should eq(Fetch::Step::FetchCommit)
      end
    end

    context "just past the boundary of a whole commit id" do
      it "clones a complete mirror" do
        step = Facts.new(:short_commit, :shallow, locked: false, offline: false, refused: false).step
        step.should_not eq(Fetch::Step::FetchCommit)
        step.should eq(Fetch::Step::CloneMirror)
      end
    end
  end
end

describe Shards::GitFetch::Cache do
  describe "#complete?" do
    it "is true for a full mirror" { Fetch::Cache::Mirror.complete?.should be_true }

    context "at the boundary of a mirror that holds the commit" do
      it "is true as well" { Fetch::Cache::MirrorHolding.complete?.should be_true }
    end

    context "just past the boundary of a full mirror" do
      it "is false, whatever a shallow cache holds" do
        Fetch::Cache.values.reject(&.complete?).should eq([Fetch::Cache::Missing, Fetch::Cache::Shallow, Fetch::Cache::ShallowHolding])
        Fetch::Cache::ShallowHolding.complete?.should be_false
      end
    end
  end

  describe "#holding?" do
    it "is true when a mirror has the wanted commit" { Fetch::Cache::MirrorHolding.holding?.should be_true }

    context "at the boundary of a cache with that one commit" do
      it "is true as well" { Fetch::Cache::ShallowHolding.holding?.should be_true }
    end

    context "just past the boundary of the wanted commit" do
      it "is false, for a full mirror too" do
        Fetch::Cache.values.reject(&.holding?).should eq([Fetch::Cache::Missing, Fetch::Cache::Shallow, Fetch::Cache::Mirror])
        Fetch::Cache::Mirror.holding?.should be_false
      end
    end
  end
end
