module Shards
  # The facts that decide what Minecart asks a Git server for next, and the
  # decision itself: `#step` reads nothing but these values, so every
  # combination can be checked in memory. `GitResolver` gathers the facts and
  # carries out the step.
  struct GitFetch
    # What the caller needs from the library.
    enum Wanted : UInt8
      # The list of releases and branches to choose from.
      Refs
      # The files at a tag.
      Tag
      # The files at the tip of a branch, or of the default branch.
      Branch
      # The files of a commit given by all 40 digits.
      FullCommit
      # The files of a commit given by any other number of digits.
      ShortCommit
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

      def holding? : Bool
        shallow_holding? || mirror_holding?
      end
    end

    enum Step : UInt8
      # Read the cache as it is.
      UseCache
      # Stop: the cache lacks the locked commit and `--local` forbids fetching.
      ReportMissingCache
      # Ask the server for its refs, without any commit.
      ListRefs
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
    end

    def initialize(@wanted : Wanted, @cache : Cache, *, @locked : Bool, @offline : Bool, @refused : Bool)
    end

    # *locked* means `shard.lock` decides the version, *offline* is `--local`,
    # and *refused* means only a full mirror will do: the server turned down a
    # small fetch in this run, or the lock names an abbreviated commit.
    def step : Step
      return offline_step if @offline
      return mirror_step if @refused || @wanted.short_commit?
      return locked_step if @locked
      return mirror_step if @cache.complete?
      return Step::ListRefs if @wanted.refs?
      @cache.holding? ? Step::UseCache : Step::FetchCommit
    end

    private def offline_step : Step
      @locked && !@cache.holding? ? Step::ReportMissingCache : Step::UseCache
    end

    private def mirror_step : Step
      @cache.complete? ? Step::RefreshMirror : Step::CloneMirror
    end

    private def locked_step : Step
      if @cache.holding?
        @wanted.tag? ? Step::CompareTag : Step::UseCache
      else
        @cache.complete? ? Step::FetchCommitWithHistory : Step::FetchCommit
      end
    end
  end
end
