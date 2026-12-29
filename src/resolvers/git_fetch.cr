module Shards
  # The facts that decide what Minecart asks a Git server for next, and the two
  # decisions made from them: `#step`, and what follows its outcome, `#after`.
  # Both read nothing but these values, so every combination can be checked in
  # memory. `GitResolver` gathers the facts, carries out the step and keeps the
  # `Progress` it is given.
  struct GitFetch
    # What the caller needs from the library.
    enum Wanted : UInt8
      # The list of releases and branches to choose from.
      Refs
      # `shard.yml` of several releases to choose from.
      Manifests
      # The files at a tag.
      Tag
      # The files at the tip of a branch, or of the default branch.
      Branch
      # The files of a commit given by all 40 digits.
      FullCommit
      # The files of a commit given by any other number of digits.
      ShortCommit
      # Every commit of the library.
      Repository
    end

    # What the cache holds for the library. "Holding" means it has the wanted
    # commit, and for a tag or branch that it is the one the server lists.
    enum Cache : UInt8
      Missing
      Shallow
      ShallowHolding
      Mirror
      MirrorHolding

      # Every commit of the server at the time of the last refresh.
      def complete? : Bool
        mirror? || mirror_holding?
      end

      # The wanted commit is there, and is still the right one.
      def holding? : Bool
        shallow_holding? || mirror_holding?
      end
    end

    # What to do next. Only one is taken at a time, and `#after` decides what
    # follows it.
    enum Step : UInt8
      # Read the cache as it is.
      UseCache
      # Stop: there is no cache, or it lacks the locked commit, and `--local`
      # forbids fetching.
      ReportMissingCache
      # Ask the server for its refs, without any commit.
      ListRefs
      # Read `shard.yml` of several releases in a temporary repository.
      FetchManifests
      # Fetch the cached locked tag again only if the server moved it.
      CompareTag
      # Fetch the wanted commit alone.
      FetchCommit
      # Fetch the wanted commit with its history, so a mirror stays complete.
      FetchCommitWithHistory
      # Bring the complete mirror up to date in place.
      RefreshMirror
      # Clone a complete mirror.
      CloneMirror
      # Stop: the step would write to the cache, and its lock was never free.
      ReportLockedCache

      # Whether the step belongs under the lock of the library's cache: it writes
      # there, or compares a tag that another Minecart may be writing.
      def changes_cache? : Bool
        compare_tag? || fetch_commit? || fetch_commit_with_history? || brings_mirror?
      end

      # Whether the cache is a complete, current mirror after the step.
      def brings_mirror? : Bool
        refresh_mirror? || clone_mirror?
      end
    end

    # How a step ended.
    enum Outcome : UInt8
      # It did what it says.
      Done
      # The server turned down a small fetch.
      Refused
      # Another program put its cache in place first.
      Overtaken
      # The complete mirror lacks a commit that the server listed before.
      Changed
      # The locked tag names another object on the server.
      Moved
      # The lock of the cache was never free, so the step was not taken.
      LockedOut
    end

    # What the resolver does after a step.
    enum FollowUp : UInt8
      # Read the answer from the cache or the listing.
      Answer
      # Gather the facts again and take the next step.
      LookAgain
      # Forget the listing and choose the versions again.
      StartOver
      # Stop with an error that names the library.
      GiveUp
    end

    # What one run remembers about a library between two steps.
    #
    # *refused*: only a full mirror will do, because the server turned down a
    # small fetch in this run, or the lock names an abbreviated commit.
    # *settled*: nothing more is asked of the server in this run.
    # *restarted*: the versions were already chosen again once.
    # *moved*: the locked tag in the cache is not the server's any more.
    # *locked_out*: the lock of the cache was never free, so this run only reads it.
    record Progress, refused : Bool = false, settled : Bool = false, restarted : Bool = false, moved : Bool = false, locked_out : Bool = false

    # What a step leaves behind: the new `Progress`, and what to do with it.
    record Aftermath, progress : Progress, follow_up : FollowUp

    # *locked* means that `shard.lock` decides the version, *offline* is
    # `--local`, and *progress* is what the steps before this one left.
    def initialize(@wanted : Wanted, @cache : Cache, *, @locked : Bool, @offline : Bool, @progress : Progress)
    end

    # What the cache held when the facts were gathered.
    getter cache : Cache

    # The one next step for these facts. A run that never got the lock of the
    # cache goes on with a commit that is there, and otherwise stops before it
    # would write.
    def step : Step
      due = due_step
      return due unless @progress.locked_out && due.changes_cache? && !due.compare_tag?
      holds_commit? ? Step::UseCache : Step::ReportLockedCache
    end

    # Whether the lock of the cache comes before `#step`.
    def needs_lock? : Bool
      step.changes_cache? && !@progress.locked_out
    end

    private def due_step : Step
      return offline_step if @offline
      return mirror_step if @progress.refused || @wanted.short_commit? || @wanted.repository?
      return locked_step if @locked
      return mirror_step if @cache.complete?
      return Step::ListRefs if @wanted.refs?
      return Step::FetchManifests if @wanted.manifests?
      holds_commit? ? Step::UseCache : Step::FetchCommit
    end

    # What follows when `#step` ended with *outcome*.
    def after(outcome : Outcome) : Aftermath
      case outcome
      in .done?
        settled = @locked || step.brings_mirror?
        Aftermath.new(@progress.copy_with(settled: settled), FollowUp::Answer)
      in .refused?
        Aftermath.new(@progress.copy_with(refused: true), FollowUp::LookAgain)
      in .overtaken?
        Aftermath.new(@progress, FollowUp::LookAgain)
      in .changed?
        follow_up = @progress.restarted ? FollowUp::GiveUp : FollowUp::StartOver
        Aftermath.new(@progress.copy_with(restarted: true), follow_up)
      in .moved?
        Aftermath.new(@progress.copy_with(moved: true), FollowUp::LookAgain)
      in .locked_out?
        Aftermath.new(@progress.copy_with(locked_out: true), FollowUp::LookAgain)
      end
    end

    # A tag that moved is in the cache under its name, with an earlier commit.
    private def holds_commit? : Bool
      @cache.holding? && !@progress.moved
    end

    private def offline_step : Step
      @cache.missing? || (@locked && !@cache.holding?) ? Step::ReportMissingCache : Step::UseCache
    end

    private def mirror_step : Step
      @cache.complete? ? Step::RefreshMirror : Step::CloneMirror
    end

    private def locked_step : Step
      if holds_commit?
        @wanted.tag? ? Step::CompareTag : Step::UseCache
      else
        @cache.complete? ? Step::FetchCommitWithHistory : Step::FetchCommit
      end
    end
  end
end
