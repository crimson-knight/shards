require "spec"
require "../../src/resolvers/git_fetch"

private alias Fetch = Shards::GitFetch

# One combination of everything the decision depends on.
private record Facts, wanted : Fetch::Wanted, cache : Fetch::Cache, locked : Bool, offline : Bool, refused : Bool do
  def fetch : Fetch
    Fetch.new(wanted, cache, locked: locked, offline: offline, progress: Fetch::Progress.new(refused: refused))
  end

  def step : Fetch::Step
    fetch.step
  end

  # What only a full mirror can answer.
  def needs_history? : Bool
    wanted.short_commit? || wanted.repository?
  end

  # What is read without a commit in the cache.
  def about_choosing? : Bool
    wanted.refs? || wanted.manifests?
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
  Rule.new("--local reports a missing cache and a locked commit that the cache lacks",
    ->(facts : Facts) { facts.offline && (facts.cache.missing? || (facts.locked && !facts.cache.holding?)) },
    [Fetch::Step::ReportMissingCache]),
  Rule.new("--local reads whatever else the cache has",
    ->(facts : Facts) { facts.offline && !facts.cache.missing? && (!facts.locked || facts.cache.holding?) },
    [Fetch::Step::UseCache]),
  Rule.new("a complete mirror is never cloned again and never cut down",
    ->(facts : Facts) { facts.cache.complete? },
    Fetch::Step.values - [Fetch::Step::CloneMirror, Fetch::Step::FetchCommit]),
  Rule.new("only a complete mirror is refreshed or given history",
    ->(facts : Facts) { !facts.cache.complete? },
    Fetch::Step.values - [Fetch::Step::RefreshMirror, Fetch::Step::FetchCommitWithHistory]),
  Rule.new("a refusing server, an abbreviated commit or the whole repository takes the full mirror",
    ->(facts : Facts) { !facts.offline && (facts.refused || facts.needs_history?) },
    ANY_MIRROR),
  Rule.new("a server that accepts small fetches and a whole commit never cost a new mirror",
    ->(facts : Facts) { !facts.refused && !facts.needs_history? },
    Fetch::Step.values - [Fetch::Step::CloneMirror]),
  Rule.new("without a lock, a complete mirror is brought up to date first",
    ->(facts : Facts) { !facts.offline && !facts.locked && facts.cache.complete? },
    [Fetch::Step::RefreshMirror]),
  Rule.new("without a lock or a mirror, listing the versions costs only the list of refs",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.locked && !facts.cache.complete? && facts.wanted.refs? },
    [Fetch::Step::ListRefs]),
  Rule.new("without a lock or a mirror, several candidates cost only their shard.yml files",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.locked && !facts.cache.complete? && facts.wanted.manifests? },
    [Fetch::Step::FetchManifests]),
  Rule.new("a commit that the cache already holds is not downloaded again",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.cache.shallow_holding? && !facts.needs_history? && !facts.about_choosing? },
    [Fetch::Step::UseCache, Fetch::Step::CompareTag]),
  Rule.new("only a locked tag is compared with the server",
    ->(facts : Facts) { !(facts.locked && facts.wanted.tag?) },
    Fetch::Step.values - [Fetch::Step::CompareTag]),
  Rule.new("a cached locked tag is compared with the server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.cache.holding? && facts.wanted.tag? },
    [Fetch::Step::CompareTag]),
  Rule.new("a cached locked commit needs no server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.cache.holding? && !facts.wanted.tag? && !facts.needs_history? },
    [Fetch::Step::UseCache]),
  Rule.new("a missing commit is fetched, with its history only into a complete mirror",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.cache.holding? && !facts.needs_history? && (facts.locked || !(facts.about_choosing? || facts.cache.complete?)) },
    [Fetch::Step::FetchCommit, Fetch::Step::FetchCommitWithHistory]),
]

private def broken_promises(facts : Facts, step : Fetch::Step) : Array(String)
  RULES.select { |rule| rule.applies.call(facts) && !rule.list_of_steps.includes?(step) }.map(&.promise)
end

# Follows one fetch to its end on a model cache.
private record Ending, list_of_steps : Array(Fetch::Step), warnings : UInt8, complete : Bool, answered : Bool

private def follow(facts : Facts, server_accepts : Bool) : Ending
  list_of_steps = [] of Fetch::Step
  complete = facts.cache.complete?
  warnings = 0_u8
  loop do
    step = facts.step
    list_of_steps << step
    return Ending.new(list_of_steps, warnings, complete, answered: false) if step.report_missing_cache?

    small_fetch = step.fetch_manifests? || step.compare_tag? || step.fetch_commit? || step.fetch_commit_with_history?
    outcome = small_fetch && !server_accepts ? Fetch::Outcome::Refused : Fetch::Outcome::Done
    warnings += 1 if outcome.refused?
    complete = true if step.clone_mirror?
    complete = false if step.fetch_commit? && outcome.done?
    aftermath = facts.fetch.after(outcome)
    return Ending.new(list_of_steps, warnings, complete, answered: true) if aftermath.follow_up.answer?
    raise "no end: #{list_of_steps}" if list_of_steps.size > 3
    facts = facts.copy_with(refused: aftermath.progress.refused)
  end
end

# What an install without a lock does for one library: the solver's three
# questions, then the checksum of what it chose.
private enum Stage : UInt8
  List
  Choose
  Files
  Checksum
end

# One moment of such an install, together with the world around it. Commits are
# numbered in the order in which the tag points to them; *held* has one bit for
# each commit in the cache.
private record Moment,
  stage : Stage,
  progress : Fetch::Progress,
  listed : UInt8?,
  chosen_from : UInt8?,
  tag : UInt8,
  cache : Fetch::Cache,
  held : UInt8,
  moves_left : UInt8,
  warnings : UInt8,
  restarts : UInt8,
  steps : UInt8 do
  def holds?(commit : UInt8) : Bool
    held.bit(commit) == 1
  end

  def with_commit(commit : UInt8) : UInt8
    held | (1_u8 << commit)
  end

  def facts : Fetch
    wanted = case stage
             in .list?              then Fetch::Wanted::Refs
             in .choose?            then Fetch::Wanted::Manifests
             in .files?, .checksum? then Fetch::Wanted::Tag
             end
    seen = cache
    if cache.shallow? && wanted.tag? && listed.try { |commit| holds?(commit) }
      seen = Fetch::Cache::ShallowHolding
    end
    Fetch.new(wanted, seen, locked: false, offline: false, progress: progress)
  end

  # What others can do between two steps of this install: the server moves the
  # tag, another program publishes one commit or a complete mirror, and someone
  # deletes the cache.
  def after_others : Array(Moment)
    return [] of Moment if moves_left == 0

    waited = copy_with(moves_left: moves_left - 1)
    list_of_moments = [waited.copy_with(tag: tag + 1)]
    unless cache.complete?
      list_of_moments << waited.copy_with(cache: Fetch::Cache::Shallow, held: with_commit(tag))
      # With every commit so far, and without the ones the tag left behind.
      list_of_moments << waited.copy_with(cache: Fetch::Cache::Mirror, held: (1_u8 << (tag + 1)) - 1)
      list_of_moments << waited.copy_with(cache: Fetch::Cache::Mirror, held: 1_u8 << tag)
    end
    list_of_moments << waited.copy_with(cache: Fetch::Cache::Missing, held: 0_u8)
  end

  # Every way the due step can end, with the world as the step leaves it.
  def after_step(step : Fetch::Step) : Array({Fetch::Outcome, Moment})
    refused = {Fetch::Outcome::Refused, copy_with(warnings: warnings + 1)}
    case step
    when .use_cache?
      [{Fetch::Outcome::Done, self}]
    when .list_refs?
      [{Fetch::Outcome::Done, copy_with(listed: listed || tag)}]
    when .fetch_manifests?
      [refused, {Fetch::Outcome::Done, self}]
    when .fetch_commit?
      list_of_ends = [refused]
      if commit = listed
        list_of_ends << {Fetch::Outcome::Done, copy_with(cache: Fetch::Cache::Shallow, held: with_commit(commit))}
      end
      if cache.missing?
        list_of_ends << {Fetch::Outcome::Overtaken, copy_with(cache: Fetch::Cache::Shallow, held: with_commit(tag))}
        list_of_ends << {Fetch::Outcome::Overtaken, copy_with(cache: Fetch::Cache::Mirror, held: with_commit(tag))}
      end
      list_of_ends
    when .refresh_mirror?
      [mirrored(with_commit(tag))]
    when .clone_mirror?
      [mirrored(1_u8 << tag), mirrored((1_u8 << (tag + 1)) - 1)]
    else
      raise "#{step} in an install without a lock"
    end
  end

  private def mirrored(commits : UInt8) : {Fetch::Outcome, Moment}
    lacks = listed.try { |commit| commits.bit(commit) == 0 }
    {lacks ? Fetch::Outcome::Changed : Fetch::Outcome::Done, copy_with(cache: Fetch::Cache::Mirror, held: commits)}
  end
end

private record Walk, list_of_broken_promises : Set(String), moments : UInt32, answers : UInt32, errors : UInt32

private alias Decision = Proc(Fetch, Fetch::Outcome, Fetch::Aftermath)

# Visits every moment of every install without a lock, with up to three moves of
# others at any point, and reports the promises that *decision* breaks.
private def walk_every_install(decision : Decision) : Walk
  broken = Set(String).new
  answers = 0_u32
  errors = 0_u32
  pending = {true, false}.flat_map do |starts_with_mirror|
    cache = starts_with_mirror ? Fetch::Cache::Mirror : Fetch::Cache::Missing
    [Moment.new(Stage::List, Fetch::Progress.new, nil, nil, 0_u8, cache, starts_with_mirror ? 1_u8 : 0_u8, 3_u8, 0_u8, 0_u8, 0_u8)]
  end
  seen = pending.to_set
  while moment = pending.pop?
    list_of_next = moment.after_others
    if moment.progress.settled
      list_of_next.concat(answer(moment, broken) { answers += 1 })
    else
      facts = moment.facts
      step = facts.step
      moment.after_step(step).each do |outcome, world|
        broken << "a complete mirror stays complete" if moment.cache.complete? && !world.cache.complete?
        aftermath = decision.call(facts, outcome)
        world = world.copy_with(progress: aftermath.progress, steps: moment.steps + 1)
        broken << "a server is asked for a small fetch once more after it refused" if world.warnings > 1
        if world.steps > 12
          broken << "every install ends"
          next
        end
        case aftermath.follow_up
        in .look_again? then list_of_next << world
        in .answer?     then list_of_next.concat(answer(world, broken) { answers += 1 })
        in .give_up?
          broken << "only a second change stops the install" unless world.restarts == 1 && world.tag > 1
          errors += 1
        in .start_over?
          broken << "the versions are chosen again only after the server moved the tag" if world.tag == 0
          broken << "the versions are chosen again once at most" if world.restarts > 0
          if world.stage.checksum?
            errors += 1 # The solver is done: the person is asked to run it again.
          else
            list_of_next << world.copy_with(stage: Stage::List, listed: nil, chosen_from: nil, restarts: world.restarts + 1)
          end
        end
      end
    end
    list_of_next.each { |following| pending << following if seen.add?(following) }
  end
  Walk.new(broken, seen.size.to_u32, answers, errors)
end

# The moment after the question of this stage has its answer.
private def answer(moment : Moment, broken : Set(String), & : ->) : Array(Moment)
  # A complete mirror that was just refreshed gives the listing itself.
  moment = moment.copy_with(listed: moment.tag) if moment.listed.nil? && moment.progress.settled
  listed = moment.listed || raise "an answer without a listing"
  case moment.stage
  in .list?   then [moment.copy_with(stage: Stage::Choose)]
  in .choose? then [moment.copy_with(stage: Stage::Files, chosen_from: listed)]
  in .files?, .checksum?
    broken << "the shard.yml, the files and the checksum come from one commit" unless moment.chosen_from == listed
    # Someone who deletes the cache of a settled run gets Git's error.
    broken << "the chosen commit is in the cache" unless moment.holds?(listed) || moment.cache.missing? || moment.progress.settled
    return [moment.copy_with(stage: Stage::Checksum)] if moment.stage.files?
    yield
    [] of Moment
  end
end

private RUNNING_DECISION = Decision.new { |facts, outcome| facts.after(outcome) }

describe Shards::GitFetch do
  describe "#step" do
    it "fetches the chosen commit alone when neither lock nor cache has it" do
      Facts.new(:tag, :missing, locked: false, offline: false, refused: false).step.should eq(Fetch::Step::FetchCommit)
    end

    it "keeps every promise in every combination, and the promises leave one step each" do
      list_of_facts = every_combination
      list_of_facts.size.should eq(280)
      list_of_facts.each do |facts|
        broken_promises(facts, facts.step).should eq([] of String), facts.to_s
        Fetch::Step.values.select { |step| broken_promises(facts, step).empty? }.should eq([facts.step]), facts.to_s
      end
    end

    it "names the promise that a broken decision breaks" do
      first_install = Facts.new(:tag, :missing, locked: false, offline: false, refused: false)
      broken_promises(first_install, Fetch::Step::CloneMirror).should contain("a server that accepts small fetches and a whole commit never cost a new mirror")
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

  describe "#after" do
    it "remembers a refusal and looks again" do
      facts = Facts.new(:tag, :missing, locked: false, offline: false, refused: false)
      facts.fetch.after(:refused).should eq(Fetch::Aftermath.new(Fetch::Progress.new(refused: true), :look_again))
    end

    it "is settled by a lock or a complete mirror, and only then" do
      every_combination.reject(&.step.report_missing_cache?).each do |facts|
        aftermath = facts.fetch.after(:done)
        aftermath.follow_up.should eq(Fetch::FollowUp::Answer)
        aftermath.progress.should eq(Fetch::Progress.new(facts.refused, settled: facts.locked || ANY_MIRROR.includes?(facts.step))), facts.to_s
      end
    end

    it "ends every fetch with an answer, at most one warning and a mirror left complete" do
      every_combination.reject(&.refused).each do |facts|
        {true, false}.each do |server_accepts|
          ending = follow(facts, server_accepts)
          ending.list_of_steps.size.should be <= 2, facts.to_s
          ending.warnings.should eq(ending.list_of_steps.size - 1), facts.to_s
          ending.complete.should be_true, facts.to_s if facts.cache.complete?
          ending.warnings.should eq(0), facts.to_s if server_accepts || facts.offline
          unless ending.answered
            facts.offline.should be_true, facts.to_s
            (facts.cache.missing? || (facts.locked && !facts.cache.holding?)).should be_true, facts.to_s
          end
        end
      end
    end

    it "keeps every promise in every install without a lock, whatever others do meanwhile" do
      walk = walk_every_install(RUNNING_DECISION)
      walk.list_of_broken_promises.should be_empty
      walk.moments.should be > 1000
      walk.answers.should be > 0
      walk.errors.should be > 0
    end

    {
      "a server is asked for a small fetch once more after it refused" => Decision.new { |facts, outcome|
        aftermath = facts.after(outcome)
        aftermath.copy_with(progress: aftermath.progress.copy_with(refused: false))
      },
      "every install ends" => Decision.new { |facts, outcome|
        outcome.done? ? facts.after(outcome).copy_with(follow_up: Fetch::FollowUp::LookAgain) : facts.after(outcome)
      },
      "the versions are chosen again once at most" => Decision.new { |facts, outcome|
        aftermath = facts.after(outcome)
        aftermath.follow_up.give_up? ? aftermath.copy_with(follow_up: Fetch::FollowUp::StartOver) : aftermath
      },
      "the chosen commit is in the cache" => Decision.new { |facts, outcome|
        outcome.overtaken? ? facts.after(:done) : facts.after(outcome)
      },
    }.each do |promise, broken_decision|
      it "names the promise that a broken decision breaks: #{promise}" do
        walk_every_install(broken_decision).list_of_broken_promises.should contain(promise)
      end
    end

    context "at the boundary of the first change" do
      it "chooses the versions again" do
        facts = Facts.new(:tag, :missing, locked: false, offline: false, refused: true)
        facts.fetch.after(:changed).should eq(Fetch::Aftermath.new(Fetch::Progress.new(refused: true, restarted: true), :start_over))
      end
    end

    context "just past the boundary of the first change" do
      it "gives up" do
        progress = Fetch::Progress.new(refused: true, restarted: true)
        facts = Fetch.new(:tag, :missing, locked: false, offline: false, progress: progress)
        facts.after(:changed).follow_up.should_not eq(Fetch::FollowUp::StartOver)
        facts.after(:changed).should eq(Fetch::Aftermath.new(progress, :give_up))
      end
    end
  end
end

describe Shards::GitFetch::Step do
  describe "#changes_cache?" do
    it "is true for a fetch into the cache" { Fetch::Step::FetchCommit.changes_cache?.should be_true }

    context "at the boundary of a comparison that can end in a fetch" do
      it "is true as well" { Fetch::Step::CompareTag.changes_cache?.should be_true }
    end

    context "just past the boundary of the cache" do
      it "is false for reading, listing and the temporary repository" do
        Fetch::Step.values.reject(&.changes_cache?).should eq([
          Fetch::Step::UseCache, Fetch::Step::ReportMissingCache, Fetch::Step::ListRefs, Fetch::Step::FetchManifests,
        ])
        Fetch::Step::FetchManifests.changes_cache?.should be_false
      end
    end
  end

  describe "#brings_mirror?" do
    it "is true for a clone" { Fetch::Step::CloneMirror.brings_mirror?.should be_true }

    context "at the boundary of a mirror that is there" do
      it "is true for its refresh" { Fetch::Step::RefreshMirror.brings_mirror?.should be_true }
    end

    context "just past the boundary of a refresh" do
      it "is false for one commit with its history" { Fetch::Step::FetchCommitWithHistory.brings_mirror?.should be_false }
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
