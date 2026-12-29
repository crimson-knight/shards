require "spec"
require "../../src/resolvers/git_fetch"

private alias Fetch = Shards::GitFetch

# One combination of everything the decision depends on.
private record Facts, wanted : Fetch::Wanted, cache : Fetch::Cache, locked : Bool, offline : Bool, refused : Bool, moved : Bool = false, locked_out : Bool = false do
  def fetch : Fetch
    Fetch.new(wanted, cache, locked: locked, offline: offline, progress: progress)
  end

  def progress : Fetch::Progress
    Fetch::Progress.new(refused: refused, moved: moved, locked_out: locked_out)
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

  # Whether the cache has the wanted commit, of the server's present tag.
  def current? : Bool
    cache.holding? && !moved
  end

  # A question that the server alone answers.
  def without_cache? : Bool
    about_choosing? && !refused && !locked && !cache.complete?
  end
end

private def every_combination : Array(Facts)
  list_of_facts = [] of Facts
  Fetch::Wanted.values.each do |wanted|
    Fetch::Cache.values.each do |cache|
      {true, false}.each do |locked|
        {true, false}.each do |offline|
          {true, false}.each do |refused|
            {true, false}.each do |moved|
              {true, false}.each { |locked_out| list_of_facts << Facts.new(wanted, cache, locked, offline, refused, moved, locked_out) }
            end
          end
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
private WRITES     = ANY_MIRROR + [Fetch::Step::FetchCommit, Fetch::Step::FetchCommitWithHistory]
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
  Rule.new("a run that never got the lock of the cache writes nothing there",
    ->(facts : Facts) { facts.locked_out },
    Fetch::Step.values - WRITES),
  Rule.new("a run that never got the lock goes on with a commit that is there",
    ->(facts : Facts) { facts.locked_out && !facts.offline && facts.current? && !facts.without_cache? },
    [Fetch::Step::UseCache, Fetch::Step::CompareTag]),
  Rule.new("a run that never got the lock stops when the commit is not there",
    ->(facts : Facts) { facts.locked_out && !facts.offline && !facts.current? && !facts.without_cache? },
    [Fetch::Step::ReportLockedCache]),
  Rule.new("only a run that never got the lock stops for it",
    ->(facts : Facts) { !facts.locked_out },
    Fetch::Step.values - [Fetch::Step::ReportLockedCache]),
  Rule.new("a refusing server, an abbreviated commit or the whole repository takes the full mirror",
    ->(facts : Facts) { !facts.offline && !facts.locked_out && (facts.refused || facts.needs_history?) },
    ANY_MIRROR),
  Rule.new("a server that accepts small fetches and a whole commit never cost a new mirror",
    ->(facts : Facts) { !facts.refused && !facts.needs_history? },
    Fetch::Step.values - [Fetch::Step::CloneMirror]),
  Rule.new("without a lock, a complete mirror is brought up to date first",
    ->(facts : Facts) { !facts.offline && !facts.locked_out && !facts.locked && facts.cache.complete? },
    [Fetch::Step::RefreshMirror]),
  Rule.new("without a lock or a mirror, listing the versions costs only the list of refs",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.locked && !facts.cache.complete? && facts.wanted.refs? },
    [Fetch::Step::ListRefs]),
  Rule.new("without a lock or a mirror, several candidates cost only their shard.yml files",
    ->(facts : Facts) { !facts.offline && !facts.refused && !facts.locked && !facts.cache.complete? && facts.wanted.manifests? },
    [Fetch::Step::FetchManifests]),
  Rule.new("a commit that the cache already holds is not downloaded again",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.cache.shallow_holding? && facts.current? && !facts.needs_history? && !facts.about_choosing? },
    [Fetch::Step::UseCache, Fetch::Step::CompareTag]),
  Rule.new("only a locked tag is compared with the server, and never after a refusal",
    ->(facts : Facts) { !(facts.locked && facts.wanted.tag?) || facts.refused },
    Fetch::Step.values - [Fetch::Step::CompareTag]),
  Rule.new("a cached locked tag is compared with the server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.current? && facts.wanted.tag? },
    [Fetch::Step::CompareTag]),
  Rule.new("a cached locked commit needs no server",
    ->(facts : Facts) { !facts.offline && !facts.refused && facts.locked && facts.current? && !facts.wanted.tag? && !facts.needs_history? },
    [Fetch::Step::UseCache]),
  Rule.new("a missing commit, or a tag that moved, is fetched, with its history only into a complete mirror",
    ->(facts : Facts) { !facts.offline && !facts.locked_out && !facts.refused && !facts.current? && !facts.needs_history? && (facts.locked || !(facts.about_choosing? || facts.cache.complete?)) },
    [Fetch::Step::FetchCommit, Fetch::Step::FetchCommitWithHistory]),
]

private def broken_promises(facts : Facts, step : Fetch::Step) : Array(String)
  RULES.select { |rule| rule.applies.call(facts) && !rule.list_of_steps.includes?(step) }.map(&.promise)
end

# What one fetch meets: a server that sends single commits or not, a locked tag
# that is still the same or not, and a cache whose lock is free or never is.
private record Surroundings, server_accepts : Bool, tag_moved : Bool, lock_is_free : Bool

private SURROUNDINGS = {true, false}.to_a.flat_map do |server_accepts|
  {true, false}.to_a.flat_map do |tag_moved|
    {true, false}.map { |lock_is_free| Surroundings.new(server_accepts, tag_moved, lock_is_free) }.to_a
  end
end

# How a fetch ended. *current*: the cache has the commit that the server's tag,
# branch or commit names now.
private record Ending, list_of_steps : Array(Fetch::Step), warnings : UInt8, complete : Bool, current : Bool, answered : Bool

# Follows one fetch to its end on a model cache.
private def follow(facts : Facts, around : Surroundings) : Ending
  list_of_steps = [] of Fetch::Step
  complete = facts.cache.complete?
  current = facts.cache.holding?
  warnings = 0_u8
  loop do
    if facts.fetch.needs_lock? && !around.lock_is_free
      outcome = Fetch::Outcome::LockedOut
    else
      step = facts.step
      list_of_steps << step
      return Ending.new(list_of_steps, warnings, complete, current, answered: false) if step.report_missing_cache? || step.report_locked_cache?

      small_fetch = step.fetch_manifests? || step.compare_tag? || step.fetch_commit? || step.fetch_commit_with_history?
      outcome = small_fetch && !around.server_accepts ? Fetch::Outcome::Refused : Fetch::Outcome::Done
      outcome = Fetch::Outcome::Moved if step.compare_tag? && outcome.done? && around.tag_moved
      warnings += 1 if outcome.refused?
      current = false if outcome.moved?
      if outcome.done? && WRITES.includes?(step)
        current = true
        complete = !step.fetch_commit?
      end
    end
    aftermath = facts.fetch.after(outcome)
    return Ending.new(list_of_steps, warnings, complete, current, answered: true) if aftermath.follow_up.answer?
    raise "no end: #{list_of_steps}" if list_of_steps.size > 4
    progress = aftermath.progress
    facts = facts.copy_with(refused: progress.refused, moved: progress.moved, locked_out: progress.locked_out)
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
# each commit in the cache. *chosen_from* is the commit whose `shard.yml` was
# read, and stays until the run forgets it. *removed* means that someone else
# took the listed commit out of the cache after the last question was settled.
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
  lockouts : UInt8,
  removed : Bool,
  steps : UInt8 do
  def holds?(commit : UInt8) : Bool
    held.bit(commit) == 1
  end

  def has_listed_commit? : Bool
    listed.try { |commit| holds?(commit) } || false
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
    if wanted.tag? && has_listed_commit?
      seen = Fetch::Cache::ShallowHolding if cache.shallow?
      # A mirror is looked into only when it cannot be refreshed.
      seen = Fetch::Cache::MirrorHolding if cache.mirror? && progress.locked_out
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
    list_of_moments.map do |following|
      following.copy_with(removed: following.removed || (has_listed_commit? && !following.has_listed_commit?))
    end
  end

  # Every way the due step can end, with the world as the step leaves it.
  def after_step(step : Fetch::Step) : Array({Fetch::Outcome, Moment})
    list_of_ends = ends_of(step)
    list_of_ends << {Fetch::Outcome::LockedOut, copy_with(lockouts: lockouts + 1)} if facts.needs_lock?
    list_of_ends
  end

  private def ends_of(step : Fetch::Step) : Array({Fetch::Outcome, Moment})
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

private record Walk, list_of_broken_promises : Set(String), moments : UInt32, answers : UInt32, read_failures : UInt32, errors : UInt32

private alias Decision = Proc(Fetch, Fetch::Outcome, Fetch::Aftermath)

# Visits every moment of every install without a lock, with up to three moves of
# others at any point, and reports the promises that *decision* breaks. A run
# that starts over forgets the `shard.yml` files it read, unless
# *keeps_manifests* breaks that.
private def walk_every_install(decision : Decision, *, keeps_manifests : Bool = false) : Walk
  broken = Set(String).new
  answers = 0_u32
  read_failures = 0_u32
  errors = 0_u32
  pending = {true, false}.flat_map do |starts_with_mirror|
    cache = starts_with_mirror ? Fetch::Cache::Mirror : Fetch::Cache::Missing
    [Moment.new(Stage::List, Fetch::Progress.new, nil, nil, 0_u8, cache, starts_with_mirror ? 1_u8 : 0_u8, 3_u8, 0_u8, 0_u8, 0_u8, false, 0_u8)]
  end
  seen = pending.to_set
  while moment = pending.pop?
    list_of_next = moment.after_others
    facts = moment.facts
    step = facts.step
    if moment.progress.settled
      list_of_next.concat(answer(moment, broken) { |found| found ? (answers += 1) : (read_failures += 1) })
    elsif step.report_locked_cache?
      broken << "only a commit that is not there stops a run without the lock" if moment.stage >= Stage::Files && moment.has_listed_commit?
      errors += 1
    else
      moment.after_step(step).each do |outcome, world|
        broken << "a complete mirror stays complete" if moment.cache.complete? && !world.cache.complete?
        aftermath = decision.call(facts, outcome)
        world = world.copy_with(progress: aftermath.progress, steps: moment.steps + 1)
        broken << "a server is asked for a small fetch once more after it refused" if world.warnings > 1
        broken << "a run waits in vain for the lock of a cache once at most" if world.lockouts > 1
        if world.steps > 12
          broken << "every install ends"
          next
        end
        case aftermath.follow_up
        in .look_again? then list_of_next << world
        in .answer?
          # The question is answered from the cache as the step leaves it.
          world = world.copy_with(removed: false)
          list_of_next.concat(answer(world, broken) { |found| found ? (answers += 1) : (read_failures += 1) })
        in .give_up?
          broken << "only a second change stops the install" unless world.restarts == 1 && world.tag > 1
          errors += 1
        in .start_over?
          broken << "the versions are chosen again only after the server moved the tag" if world.tag == 0
          broken << "the versions are chosen again once at most" if world.restarts > 0
          if world.stage.checksum?
            errors += 1 # The solver is done: the person is asked to run it again.
          else
            chosen_from = keeps_manifests ? world.chosen_from : nil
            list_of_next << world.copy_with(stage: Stage::List, listed: nil, chosen_from: chosen_from, restarts: world.restarts + 1)
          end
        end
      end
    end
    list_of_next.each { |following| pending << following if seen.add?(following) }
  end
  Walk.new(broken, seen.size.to_u32, answers, read_failures, errors)
end

# The moment after the question of this stage has its answer. Files and checksum
# are read from the chosen commit: the block learns whether it was found. Only
# someone else who removed it may make that read fail.
private def answer(moment : Moment, broken : Set(String), & : Bool ->) : Array(Moment)
  # A complete mirror that was just refreshed gives the listing itself.
  moment = moment.copy_with(listed: moment.tag) if moment.listed.nil? && moment.progress.settled
  listed = moment.listed || raise "an answer without a listing"
  case moment.stage
  in .list?   then [moment.copy_with(stage: Stage::Choose)]
  in .choose? then [moment.copy_with(stage: Stage::Files, chosen_from: moment.chosen_from || listed)]
  in .files?, .checksum?
    unless moment.holds?(listed)
      broken << "the chosen commit is in the cache" unless moment.removed
      yield false
      return [] of Moment
    end
    broken << "the shard.yml, the files and the checksum come from one commit" unless moment.chosen_from == listed
    return [moment.copy_with(stage: Stage::Checksum)] if moment.stage.files?
    yield true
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
      list_of_facts.size.should eq(1120)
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

  describe "#needs_lock?" do
    it "is true before every step that writes to the cache" do
      every_combination.each do |facts|
        facts.fetch.needs_lock?.should be_true, facts.to_s if WRITES.includes?(facts.step)
      end
    end

    context "at the boundary of a tag that is only compared" do
      it "is true, because another install may be writing that tag" do
        Facts.new(:tag, :shallow_holding, locked: true, offline: false, refused: false).fetch.needs_lock?.should be_true
      end
    end

    context "just past the boundary of a lock that was never free" do
      it "is false: the tag is compared without it, and nothing is written" do
        facts = Facts.new(:tag, :shallow_holding, locked: true, offline: false, refused: false, locked_out: true)
        facts.step.should eq(Fetch::Step::CompareTag)
        facts.fetch.needs_lock?.should be_false
      end
    end
  end

  describe "#after" do
    it "remembers a refusal and looks again" do
      facts = Facts.new(:tag, :missing, locked: false, offline: false, refused: false)
      facts.fetch.after(:refused).should eq(Fetch::Aftermath.new(Fetch::Progress.new(refused: true), :look_again))
    end

    it "is settled by a lock or a complete mirror, and only then" do
      every_combination.reject { |facts| facts.step.report_missing_cache? || facts.step.report_locked_cache? }.each do |facts|
        aftermath = facts.fetch.after(:done)
        aftermath.follow_up.should eq(Fetch::FollowUp::Answer)
        aftermath.progress.should eq(facts.progress.copy_with(settled: facts.locked || ANY_MIRROR.includes?(facts.step))), facts.to_s
      end
    end

    it "remembers a tag that moved, and a lock that was never free, and looks again" do
      facts = Facts.new(:tag, :shallow_holding, locked: true, offline: false, refused: false)
      facts.fetch.after(:moved).should eq(Fetch::Aftermath.new(Fetch::Progress.new(moved: true), :look_again))
      facts.fetch.after(:locked_out).should eq(Fetch::Aftermath.new(Fetch::Progress.new(locked_out: true), :look_again))
    end

    it "ends every fetch with the wanted commit or a named stop, at most one warning and a mirror left complete" do
      every_combination.reject { |facts| facts.refused || facts.moved || facts.locked_out }.each do |facts|
        SURROUNDINGS.each do |around|
          ending = follow(facts, around)
          text = "#{facts} #{around}"
          ending.list_of_steps.size.should be <= 3, text
          ending.warnings.should be <= 1, text
          ending.warnings.should eq(0), text if around.server_accepts || facts.offline
          ending.complete.should be_true, text if facts.cache.complete?
          (ending.list_of_steps & WRITES).should be_empty, text unless around.lock_is_free
          last_step = ending.list_of_steps.last
          if ending.answered
            ending.current.should be_true, text unless facts.about_choosing? || facts.offline || facts.wanted.repository?
          elsif facts.offline
            last_step.should eq(Fetch::Step::ReportMissingCache), text
            (facts.cache.missing? || (facts.locked && !facts.cache.holding?)).should be_true, text
          else
            last_step.should eq(Fetch::Step::ReportLockedCache), text
            around.lock_is_free.should be_false, text
            ending.current.should be_false, text unless facts.about_choosing? || facts.wanted.repository?
          end
        end
      end
    end

    it "keeps every promise in every install without a lock, whatever others do meanwhile" do
      walk = walk_every_install(RUNNING_DECISION)
      walk.list_of_broken_promises.should be_empty
      walk.moments.should be > 1000
      walk.answers.should be > 0
      walk.read_failures.should be > 0
      walk.errors.should be > 0
    end

    it "names the promise that a manifest kept through a new choice breaks" do
      walk_every_install(RUNNING_DECISION, keeps_manifests: true).list_of_broken_promises.to_a.should eq([
        "the shard.yml, the files and the checksum come from one commit",
      ])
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
      "a run waits in vain for the lock of a cache once at most" => Decision.new { |facts, outcome|
        aftermath = facts.after(outcome)
        aftermath.copy_with(progress: aftermath.progress.copy_with(locked_out: false))
      },
    }.each do |promise, broken_decision|
      it "names the promise that a broken decision breaks: #{promise}" do
        walk_every_install(broken_decision).list_of_broken_promises.should contain(promise)
      end
    end

    {
      "a cache that another program published first" => Fetch::Outcome::Overtaken,
      "a mirror that lost the listed commit"         => Fetch::Outcome::Changed,
      "a server that refused"                        => Fetch::Outcome::Refused,
      "a cache whose lock was never free"            => Fetch::Outcome::LockedOut,
    }.each do |event, taken_for_success|
      it "names the missing commit when a decision takes #{event} for success" do
        decision = Decision.new { |facts, outcome| facts.after(outcome == taken_for_success ? Fetch::Outcome::Done : outcome) }
        walk_every_install(decision).list_of_broken_promises.should contain("the chosen commit is in the cache")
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

    context "at the boundary of a comparison with the cached tag" do
      it "is true as well" { Fetch::Step::CompareTag.changes_cache?.should be_true }
    end

    context "just past the boundary of the cache" do
      it "is false for reading, listing, stopping and the temporary repository" do
        Fetch::Step.values.reject(&.changes_cache?).should eq([
          Fetch::Step::UseCache, Fetch::Step::ReportMissingCache, Fetch::Step::ListRefs, Fetch::Step::FetchManifests, Fetch::Step::ReportLockedCache,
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
