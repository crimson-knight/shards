require "uri"
require "./resolver"
require "./git_fetch"
require "../versions"
require "../logger"
require "../helpers"
require "../tree_store"
require "../install_scoped_memo"

module Shards
  abstract struct GitRef < Ref
    def full_info
      to_s
    end
  end

  struct GitBranchRef < GitRef
    def initialize(@branch : String)
    end

    def to_git_ref
      "refs/heads/#{@branch}"
    end

    def to_s(io)
      io << "branch " << @branch
    end

    def to_yaml(yaml)
      yaml.scalar "branch"
      yaml.scalar @branch
    end
  end

  struct GitTagRef < GitRef
    def initialize(@tag : String)
    end

    def to_git_ref
      "refs/tags/#{@tag}"
    end

    def to_s(io)
      io << "tag " << @tag
    end

    def to_yaml(yaml)
      yaml.scalar "tag"
      yaml.scalar @tag
    end
  end

  struct GitCommitRef < GitRef
    getter commit : String

    def initialize(@commit : String)
    end

    # Whether all 40 digits are given, so a server can be asked for the commit.
    def full? : Bool
      @commit.matches?(/\A[0-9a-f]{40}\z/)
    end

    def =~(other : GitCommitRef)
      commit.starts_with?(other.commit) || other.commit.starts_with?(commit)
    end

    def to_git_ref
      @commit
    end

    def to_s(io)
      io << "commit " << @commit[0...7]
    end

    def full_info
      "commit #{@commit}"
    end

    def to_yaml(yaml)
      yaml.scalar "commit"
      yaml.scalar @commit
    end
  end

  struct GitHeadRef < GitRef
    def to_git_ref
      "HEAD"
    end

    def to_s(io)
      io << "HEAD"
    end

    def to_yaml(yaml)
      raise NotImplementedError.new("GitHeadRef is for internal use only")
    end
  end

  class GitResolver < Resolver
    @@has_git_command : Bool?
    @@git_column_never : String?
    @@git_version : String?

    @origin_url : String?
    @locked_version : Version?

    # The server's refs and their object ids, once listed in this run. Until
    # then, and with a complete mirror, the cache answers.
    @listed_refs : Hash(String, String)?

    # `shard.yml` of each candidate release that was read without its other
    # files; nil for a release that has none.
    @manifests_by_version = {} of Version => String?

    # Whether only a full mirror will do in this run: the server turned down a
    # small fetch, or the lock names an abbreviated commit.
    @small_fetch_refused = false

    # Another process that adds a commit to the same shallow cache holds Git's
    # `shallow.lock` for the length of its download. A lock that stays for a
    # minute was left by a crash; the full mirror then replaces that cache.
    SHALLOW_LOCK_TRIES = 120_u8
    class_property shallow_lock_pause : Time::Span = 500.milliseconds

    def self.key
      "git"
    end

    private KNOWN_PROVIDERS = {
      "www.github.com",
      "github.com",
      "www.bitbucket.com",
      "bitbucket.com",
      "www.gitlab.com",
      "gitlab.com",
      "www.codeberg.org",
      "codeberg.org",
    }

    def self.normalize_key_source(key : String, source : String) : {String, String}
      case key
      when "git"
        uri = URI.parse(source)
        downcased_host = uri.host.try &.downcase
        scheme = uri.scheme.try &.downcase
        if scheme.in?("git", "http", "https") && downcased_host && downcased_host.in?(KNOWN_PROVIDERS)
          # browsers are requested to enforce HTTP Strict Transport Security
          uri.scheme = "https"
          downcased_path = uri.path.downcase
          uri.path = downcased_path.ends_with?(".git") ? downcased_path : "#{downcased_path}.git"
          uri.host = downcased_host.lchop("www.")
          {"git", uri.to_s}
        else
          {"git", source}
        end
      when "github", "bitbucket", "gitlab"
        {"git", "https://#{key}.com/#{source.downcase}.git"}
      when "codeberg"
        {"git", "https://#{key}.org/#{source.downcase}.git"}
      else
        raise "Unknown resolver #{key}"
      end
    end

    protected def self.has_git_command?
      if @@has_git_command.nil?
        @@has_git_command = (Process.run("git", ["--version"]).success? rescue false)
      end
      @@has_git_command
    end

    protected def self.git_version
      @@git_version ||= `git --version`.strip[12..-1]
    end

    protected def self.git_column_never
      @@git_column_never ||= Versions.compare(git_version, "1.7.11") < 0 ? "--column=never" : ""
    end

    def read_spec(version : Version) : String?
      return @manifests_by_version[version] if @manifests_by_version.has_key?(version)

      ref = git_ref(version)
      cache_files_of(ref)

      if file_exists?(ref, SPEC_FILENAME)
        capture("git show --end-of-options #{Process.quote("#{ref.to_git_ref}:#{SPEC_FILENAME}")} --")
      else
        report_missing_spec(ref)
        nil
      end
    end

    private def report_missing_spec(ref : GitRef) : Nil
      Log.debug { "Missing \"#{SPEC_FILENAME}\" for #{name.inspect} at #{ref}" }
    end

    private def spec_at_ref(ref : GitRef, commit) : Spec
      unless file_exists?(ref, SPEC_FILENAME)
        raise Error.new "No #{SPEC_FILENAME} was found for shard #{name.inspect} at commit #{commit}"
      end

      spec_yaml = capture("git show --end-of-options #{Process.quote("#{ref.to_git_ref}:#{SPEC_FILENAME}")} --")
      begin
        Spec.from_yaml(spec_yaml)
      rescue error : Error
        raise Error.new "Invalid #{SPEC_FILENAME} for shard #{name.inspect} at commit #{commit}: #{error.message}"
      end
    end

    private def spec?(version)
      spec(version)
    rescue Error
    end

    def available_releases : Array(Version)
      update_local_cache
      versions_from_tags
    end

    def latest_version_for_ref(ref : GitRef?) : Version
      ref ||= GitHeadRef.new
      cache_files_of(ref)
      begin
        commit = commit_sha1_at(ref)
      rescue Error
        raise ref_not_found(ref)
      end

      spec = spec_at_ref(ref, commit)
      Version.new "#{spec.version.value}+git.commit.#{commit}"
    end

    private def ref_not_found(ref : GitRef) : Error
      Error.new "Could not find #{ref.full_info} for shard #{name.inspect} in the repository #{source}"
    end

    def matches_ref?(ref : GitRef, version : Version)
      case ref
      when GitCommitRef
        ref =~ git_ref(version)
      when GitBranchRef, GitHeadRef
        # TODO: check if version is the branch
        version.has_metadata?
      else
        # TODO: check branch and tags
        true
      end
    end

    protected def versions_from_tags
      list_of_tags =
        if listed = @listed_refs
          listed.keys.compact_map(&.lchop?("refs/tags/"))
        else
          capture("git tag --list #{GitResolver.git_column_never}").lines
        end
      list_of_tags.compact_map { |tag| Version.new($1) if tag =~ VERSION_TAG }
    end

    # Writes *version*'s files to *install_path* from the tree store: as one
    # APFS clone of the stored tree where the volume allows it (sharing its
    # blocks), and as a plain copy elsewhere. The store checks each tree out
    # of the mirror once. *install_path* must be missing or an empty
    # directory.
    def install_sources(version : Version, install_path : String) : Nil
      install_verified_sources(version, install_path)
      nil
    end

    # Writes *version*'s files to *install_path* like `install_sources` and
    # returns the store's `sha256-v2:` digest of the tree it copied, which the
    # copy has too: the destination was missing or empty.
    def install_verified_sources(version : Version, install_path : String) : String
      Dir.mkdir_p(File.dirname(install_path))
      tree_id = tree_hash_for(version)
      store = TreeStore.in_cache
      with_verified_tree_of(tree_id, store) do |tree|
        Helpers.clone_or_copy_tree(tree.files_path, install_path)
        # The tree was just verified: later checks in this install reuse it.
        @@verified_records_by_key.remember(verified_record_key(tree_id, store), tree.record)
        tree.digest
      end
    end

    # Yields the tree store's verified copy of *version*'s tree. The store
    # checks the tree out of the mirror and hashes it once per tree id; later
    # calls, in this run or the next, reuse its recorded digest while every
    # entry keeps its recorded stats. When the cache cannot be written, the
    # tree is checked out to a temporary directory and hashed there instead.
    def with_verified_tree(version : Version, & : TreeStore::VerifiedTree -> T) : T forall T
      with_verified_tree_of(tree_hash_for(version), TreeStore.in_cache) { |tree| yield tree }
    end

    @@verified_records_by_key = InstallScopedMemo(TreeStore::TreeRecord).new

    # The store's record of *version*'s tree: its digest and entry paths.
    # During an install each tree is verified once (see `InstallScopedMemo`);
    # later reads of the same tree id reuse that record. A Git tree id names
    # its content, so another process that stores the same tree id meanwhile
    # stores the same digest and paths; a script start ends the reuse.
    def verified_tree_record(version : Version) : TreeStore::TreeRecord
      tree_id = tree_hash_for(version)
      store = TreeStore.in_cache
      @@verified_records_by_key.fetch(verified_record_key(tree_id, store)) { with_verified_tree_of(tree_id, store, &.record) }
    end

    private def verified_record_key(tree_id : String, store : TreeStore) : String
      File.join(File.expand_path(store.root), tree_id)
    end

    private def with_verified_tree_of(tree_id : String, store : TreeStore, & : TreeStore::VerifiedTree -> T) : T forall T
      # Check out the tree id itself, not the tag or commit: another install
      # sharing the cache may move a tag in the mirror between the two reads,
      # and the store must hold the content that id names.
      extract = ->(directory : String) { check_out(tree_id, directory) }
      begin
        store.with_verified_tree(tree_id, extract) { |tree| yield tree }
      rescue ex : TreeStore::Unavailable
        Log.debug { "#{ex.message}; using a temporary checkout of #{name}" }
        TreeStore.with_temporary_tree(tree_id, extract) { |tree| yield tree }
      end
    end

    # Writes the files of *ref* into the existing *directory*.
    private def check_out(ref : GitRef, directory : String) : Nil
      check_out(ref.to_git_ref, directory)
    end

    # Writes the files of the commit, tag or tree *tree_ish* into the existing
    # *directory*.
    private def check_out(tree_ish : String, directory : String) : Nil
      # A scratch index per checkout, so concurrent Minecart runs that share
      # the mirror in the cache never contend for its index.lock.
      index_file = File.tempname("minecart-git-index")
      begin
        run "git --work-tree=#{Process.quote(directory)} checkout #{Process.quote(tree_ish)} -- .", env: {"GIT_INDEX_FILE" => index_file}
      ensure
        File.delete?(index_file)
      end
    end

    def commit_sha1_at(ref : GitRef) : String
      capture("git log -n 1 --pretty=%H --end-of-options #{Process.quote(ref.to_git_ref)} --").strip
    end

    # The commit's root tree id from the Git mirror, used to verify legacy
    # `git-tree:` lock entries. New lock entries record `sha256:` instead.
    def checksum_for(version : Version) : String
      "#{LEGACY_GIT_TREE_PREFIX}#{tree_hash_for(version)}"
    end

    def tree_hash_for(version : Version) : String
      cache_files_of(git_ref(version))
      git_version = parse_git_version(version)
      commit = git_version.commit || commit_sha1_at(git_ref(version))
      capture("git rev-parse --verify --end-of-options #{Process.quote("#{commit}^{tree}")} --").strip
    end

    def local_path
      @local_path ||= begin
        uri = parse_uri(git_url)

        path = uri.path
        path += ".git" unless path.ends_with?(".git")
        path = Path[path]
        # E.g. turns "c:\local\path.git" into "c\local\path.git". Or just drops the leading slash.
        if anchor = path.anchor
          path = Path[path.drive.to_s.rchop(":"), path.relative_to(anchor)]
        end

        if host = uri.host
          File.join(Shards.cache_path, host, path)
        else
          File.join(Shards.cache_path, path)
        end
      end
    end

    def git_url
      source.strip
    end

    def parse_requirement(params : Hash(String, String)) : Requirement
      params.each do |key, value|
        case key
        when "branch"
          return GitBranchRef.new value
        when "tag"
          return GitTagRef.new value
        when "commit"
          return GitCommitRef.new value
        else
        end
      end

      super
    end

    record GitVersion, value : String, commit : String? = nil

    private def parse_git_version(version : Version) : GitVersion
      case version.value
      when VERSION_REFERENCE
        GitVersion.new version.value
      when VERSION_AT_GIT_COMMIT
        GitVersion.new $1, $2
      else
        raise Error.new("Invalid version for git resolver: #{version}")
      end
    end

    private def git_ref(version : Version) : GitRef
      git_version = parse_git_version(version)
      if commit = git_version.commit
        GitCommitRef.new commit
      else
        GitTagRef.new "v#{git_version.value}"
      end
    end

    # Selects the release tag or full commit in *version* before prefetch.
    # Returns a callback to restore this shared resolver when the install ends.
    def use_locked_version(version : Version) : Proc(Nil)
      previous_version = @locked_version
      invalidate_cache_state
      @locked_version = nil
      if version.value.matches?(VERSION_REFERENCE)
        @locked_version = version
      elsif match = version.value.match(VERSION_AT_GIT_COMMIT)
        if match[2].bytesize == 40
          @locked_version = version
        else
          @small_fetch_refused = true
        end
      end

      Proc(Nil).new do
        # The inner fetch may have made the mirror shallow or replaced it.
        @locked_version = previous_version
        invalidate_cache_state
      end
    end

    private def invalidate_cache_state : Nil
      @origin_url = nil
      @updated_cache = false
      @small_fetch_refused = false
      forget_listing
    end

    private def forget_listing : Nil
      @listed_refs = nil
      @manifests_by_version.clear
    end

    # Returns the locked candidate without looking up a branch tip or tags
    # that a single-commit cache intentionally lacks. Without a lock, the
    # `shard.yml` files of several candidate releases are fetched together; a
    # single candidate is fetched whole once its `shard.yml` is read.
    def versions_for(req : Requirement) : Array(Version)
      if locked = @locked_version
        unless Dependency.new(name, self, req).matches?(locked)
          raise LockConflict.new("#{name} requirements changed")
        end
        return [locked]
      end

      list_of_versions = super
      if @listed_refs && list_of_versions.size > 1
        fetch_manifests(list_of_versions.reject { |version| @manifests_by_version.has_key?(version) })
      end
      list_of_versions
    end

    # Fetches what choosing a version for *req* reads, so the solver can do it
    # for several libraries at the same time.
    def prefetch(req : Requirement) : Nil
      return update_local_cache if @locked_version || Shards.local?

      list_of_versions = versions_for(req)
      read_spec(list_of_versions.first) if list_of_versions.size == 1
    end

    # Makes sure that the versions to choose from are known: the locked one,
    # those of a complete mirror, or else those the server lists.
    def update_local_cache
      if locked = @locked_version
        prepare_cache(git_ref(locked))
        @updated_cache = true
      else
        prepare_cache(nil)
      end
    end

    # Makes sure that the cache holds the files of *ref*, or those of the
    # locked version.
    private def cache_files_of(ref : GitRef) : Nil
      @locked_version ? update_local_cache : prepare_cache(ref)
    end

    # Carries out the step `GitFetch` decides on for *ref*, or for the list of
    # refs when *ref* is nil.
    private def prepare_cache(ref : GitRef?) : Nil
      return if @updated_cache

      step = step_for(ref)
      case step
      in .use_cache?
      in .report_missing_cache?
        @origin_url = nil
        raise Error.new("Missing repository cache for #{name.inspect}. Please run without --local to fetch it.")
      in .list_refs?
        listed_refs
      in .compare_tag?, .fetch_commit?, .fetch_commit_with_history?
        # `GitFetch` decides on these steps only for a ref.
        fetch_files_of(ref, step) if ref
      in .refresh_mirror?, .clone_mirror?
        Log.info { "Fetching #{git_url}" }
        step.refresh_mirror? ? fetch_repository : replace_with_mirror
        forget_listing
        @updated_cache = true
      end
    rescue ex : File::Error
      raise Error.new("Could not write the repository cache for #{name.inspect}: #{ex.message}")
    end

    private def step_for(ref : GitRef?) : GitFetch::Step
      locked = !@locked_version.nil?
      if cloned_repository?
        usable = locked ? locked_origin_matches? : !origin_changed?
        delete_repository unless usable || (locked && Shards.local?)
      end

      cache = GitFetch::Cache::Missing
      if usable
        complete = valid_repository?
        # A mirror without a lock is refreshed first, whatever it holds.
        if ref && (locked || !(complete || Shards.local? || @small_fetch_refused)) && cached?(ref)
          cache = complete ? GitFetch::Cache::MirrorHolding : GitFetch::Cache::ShallowHolding
        else
          cache = complete ? GitFetch::Cache::Mirror : GitFetch::Cache::Shallow
        end
      end
      GitFetch.new(wanted_by(ref), cache, locked: locked, offline: Shards.local?, refused: @small_fetch_refused).step
    end

    private def wanted_by(ref : GitRef?) : GitFetch::Wanted
      case ref
      when Nil          then GitFetch::Wanted::Refs
      when GitTagRef    then GitFetch::Wanted::Tag
      when GitCommitRef then ref.full? ? GitFetch::Wanted::FullCommit : GitFetch::Wanted::ShortCommit
      else                   GitFetch::Wanted::Branch
      end
    end

    # Whether the cache holds the commit of *ref*. Without a lock, a tag or
    # branch counts only while it is the one the server lists.
    private def cached?(ref : GitRef) : Bool
      target = ref.to_git_ref
      if @locked_version || ref.is_a?(GitCommitRef)
        return Process.run("git", ["cat-file", "-e", "--", "#{target}^{commit}"], chdir: local_path).success?
      end

      listed_object = listed_object_of(ref)
      begin
        capture("git rev-parse --verify --end-of-options #{Process.quote(target)} --").chomp == listed_object
      rescue Error
        false
      end
    end

    # The server's refs with their object ids. An annotated tag has a second
    # entry, `refs/tags/NAME^{}`, with the commit it points to.
    private def listed_refs : Hash(String, String)
      @listed_refs ||= begin
        Log.info { "Fetching #{git_url}" }
        output = nil
        git_retry(err: "Failed to clone #{git_url}") do
          output = run_in_folder "git -c core.askPass=true ls-remote -- #{Process.quote(git_url)}", capture: true
        end
        output.to_s.lines.to_h do |line|
          object, _, ref = line.partition('\t')
          {ref, object}
        end
      end
    end

    private def listed_object_of(ref : GitRef) : String
      listed_refs[ref.to_git_ref]? || raise ref_not_found(ref)
    end

    private def fetch_files_of(ref : GitRef, step : GitFetch::Step) : Nil
      list_of_refspecs = refspecs_of(ref)
      Log.info { @listed_refs ? "Fetching #{name} #{ref}" : "Fetching #{git_url}" }
      begin
        return if step.compare_tag? && !tag_moved?(ref)

        # A complete mirror stays complete: a pin missing from it is fetched
        # with its history, so a later `update` or lockless install still
        # refreshes it in place instead of cloning it again. Any other cache
        # fetches the pin alone.
        with_history = step.fetch_commit_with_history? || (step.compare_tag? && valid_repository?)
        list_of_options = ["--quiet", "--no-tags"]
        list_of_options << "--depth 1" unless with_history
        list_of_options << "--force" unless ref.is_a?(GitCommitRef)
        fetch = "git fetch #{list_of_options.join(' ')} -- origin #{list_of_refspecs.map { |refspec| Process.quote(refspec) }.join(' ')}"
        published = cloned_repository? ? fetch_into(local_path, fetch, ref) : fetch_into_new_cache(fetch, ref)
      rescue ex : Error
        return fall_back_to_mirror(ex)
      end
      # Another process published this library's cache first.
      prepare_cache(ref) unless published
    end

    # Keeps every commit reachable across lock changes and Git garbage
    # collection, and records the name it was asked for by.
    private def refspecs_of(ref : GitRef) : Array(String)
      target = ref.to_git_ref
      return ["#{target}:refs/minecart/#{target}"] if ref.is_a?(GitCommitRef)
      return ["#{target}:#{target}"] if @locked_version

      object = listed_object_of(ref)
      list_of_refspecs = ["#{object}:refs/minecart/#{object}"]
      list_of_refspecs << "#{object}:#{target}" unless ref.is_a?(GitHeadRef)
      list_of_refspecs
    end

    # Repeating a depth-one fetch can resend an annotated tag and turn a
    # complete mirror shallow, so the tag objects are compared first.
    private def tag_moved?(ref : GitRef) : Bool
      target = ref.to_git_ref
      current = capture("git rev-parse --verify --end-of-options #{Process.quote(target)} --").chomp
      capture("git ls-remote --refs -- origin #{Process.quote(target)}").chomp != "#{current}\t#{target}"
    end

    private def fetch_into(path : String, fetch : String, ref : GitRef) : Bool
      tries = 0_u8
      loop do
        run fetch, path: path
        break
      rescue ex : Error
        tries += 1
        raise ex unless tries < SHALLOW_LOCK_TRIES && ex.message.to_s.includes?("shallow.lock")
        sleep GitResolver.shallow_lock_pause
      end
      run "git update-ref --no-deref HEAD #{listed_object_of(ref)}", path: path if ref.is_a?(GitHeadRef)
      true
    end

    # Builds the cache beside its place and moves it there only once it holds
    # the commit, so other installs never see it half made. Returns false when
    # another process put its cache there first.
    private def fetch_into_new_cache(fetch : String, ref : GitRef) : Bool
      with_staging_directory do |staging|
        create_repository(staging)
        fetch_into(staging, fetch, ref)
        begin
          File.rename(staging, local_path)
        rescue ex : File::Error
          raise ex unless cloned_repository?
          return false
        end
      end
      true
    end

    private def with_staging_directory(& : String ->) : Nil
      parent = File.dirname(local_path)
      create_folders(parent)
      staging = File.tempname("minecart-mirror", nil, dir: parent)
      Dir.mkdir(staging)
      begin
        yield staging
      ensure
        Shards::Helpers.rm_rf(staging) if Dir.exists?(staging)
      end
    end

    # `Dir.mkdir_p` fails when another install creates one of the folders at the
    # same moment, so each folder is made first and looked at second.
    private def create_folders(path : String) : Nil
      Dir.mkdir(path)
    rescue ex : File::Error
      return if Dir.exists?(path)

      parent = File.dirname(path)
      raise ex unless ex.is_a?(File::NotFoundError) && parent != path
      create_folders(parent)
      create_folders(path)
    end

    private def create_repository(path : String) : Nil
      run "git init --bare --quiet --template=", path: path
      run "git config core.askPass true", path: path
      run "git config -- remote.origin.url #{Process.quote(git_url)}", path: path
    end

    private def fall_back_to_mirror(ex : Error) : Nil
      Log.debug { ex }
      host = parse_uri(git_url).host || "localhost"
      wanted = @locked_version ? "the locked commit" : "only the chosen commit"
      Log.warn { "Could not fetch #{wanted} for #{name} from #{host}. Falling back to a full mirror." }
      @small_fetch_refused = true
      prepare_cache(nil)
    end

    # Reads `shard.yml` of every version in one go: the commits without any
    # file, then those files alone. The repository for it is temporary, so the
    # cache never holds a commit with files missing.
    private def fetch_manifests(list_of_versions : Array(Version)) : Nil
      return if list_of_versions.empty?

      directory = File.tempname("minecart-manifests")
      Dir.mkdir(directory)
      begin
        create_repository(directory)
        read_manifests(list_of_versions, directory)
      rescue ex : Error
        fall_back_to_mirror(ex)
      ensure
        Shards::Helpers.rm_rf(directory)
      end
    end

    private def read_manifests(list_of_versions : Array(Version), directory : String) : Nil
      list_of_objects = list_of_versions.map { |version| listed_object_of(git_ref(version)) }.uniq!
      fetch = "fetch --quiet --no-tags --filter=blob:none --stdin"
      run "git #{fetch} --depth 1 -- origin", path: directory,
        input: lines_of(list_of_objects.map { |object| "#{object}:refs/minecart/#{object}" })

      commits_by_version = list_of_versions.to_h do |version|
        ref = git_ref(version)
        {version, listed_refs["#{ref.to_git_ref}^{}"]? || listed_object_of(ref)}
      end
      blobs_by_commit = manifest_blobs(commits_by_version.values.uniq!, directory)
      list_of_blobs = blobs_by_commit.values.uniq!
      unless list_of_blobs.empty?
        # Without negotiation: it would offer the commits whose files are missing.
        run "git -c fetch.negotiationAlgorithm=noop #{fetch} --no-write-fetch-head --recurse-submodules=no -- origin",
          path: directory, input: lines_of(list_of_blobs)
      end

      texts_by_blob = blob_texts(list_of_blobs, directory)
      commits_by_version.each do |version, commit|
        blob = blobs_by_commit[commit]?
        report_missing_spec(git_ref(version)) unless blob
        @manifests_by_version[version] = blob ? texts_by_blob[blob] : nil
      end
    end

    private def lines_of(list_of_lines : Array(String)) : IO::Memory
      IO::Memory.new(list_of_lines.join { |line| "#{line}\n" })
    end

    # The object id of `shard.yml` in each commit that has one.
    private def manifest_blobs(list_of_commits : Array(String), directory : String) : Hash(String, String)
      blobs_by_commit = {} of String => String
      commit = ""
      listing = run("git diff-tree --stdin --root -r --raw --no-abbrev -- #{SPEC_FILENAME}",
        path: directory, capture: true, input: lines_of(list_of_commits))
      listing.to_s.each_line do |line|
        # A commit id, then `:000000 MODE 000... BLOB A<tab>shard.yml` for it.
        if line.starts_with?(':')
          facts, _, file = line.partition('\t')
          blobs_by_commit[commit] = facts.split(' ')[3] if file == SPEC_FILENAME
        else
          commit = line
        end
      end
      blobs_by_commit
    end

    private def blob_texts(list_of_blobs : Array(String), directory : String) : Hash(String, String)
      batch = IO::Memory.new(run("git cat-file --batch", path: directory, capture: true, input: lines_of(list_of_blobs)).to_s)
      list_of_blobs.to_h do |blob|
        # `BLOB blob SIZE`, the text, and a line end.
        size = batch.gets.to_s.lchop?("#{blob} blob ").try(&.to_u32?)
        raise Error.new("Failed to read #{SPEC_FILENAME} of #{name.inspect}") unless size
        text = batch.read_string(size)
        batch.skip(1)
        {blob, text}
      end
    end

    # Git applies url.*.insteadOf to ls-remote. A seeded cache must match
    # the declared host and path both before and after that rewrite.
    private def locked_origin_matches? : Bool
      configured = capture("git config --get remote.origin.url").chomp
      return false if configured.empty? || origin_changed?(configured)
      !origin_changed?
    rescue Error | URI::Error
      false
    end

    # Clones a complete mirror beside the cache and swaps it in. A shallow
    # cache can still serve offline installs while the clone runs.
    private def replace_with_mirror : Nil
      with_staging_directory do |staging|
        previous = "#{staging}.previous"
        mirror_repository(staging)
        File.rename(local_path, previous) if cloned_repository?
        begin
          File.rename(staging, local_path)
        rescue ex : File::Error
          File.rename(previous, local_path) if Dir.exists?(previous) && !cloned_repository?
          raise ex unless cloned_repository? && valid_repository?
          # Another process put its complete mirror there first.
        ensure
          Shards::Helpers.rm_rf(previous) if Dir.exists?(previous) && cloned_repository?
        end
        @origin_url = nil
      end
    end

    private def mirror_repository(destination : String) : Nil
      # The git-config option core.askPass is set to a command that is to be
      # called when git needs to ask for credentials (for example on a 401
      # response over HTTP). Setting the command to `true` effectively
      # disables the credential prompt, because `minecart install` is not to
      # be used interactively.
      # This configuration can be overridden by defining the environment
      # variable `GIT_ASKPASS`.
      git_retry(err: "Failed to clone #{git_url}") do
        run_in_folder "git clone -c core.askPass=true -c init.templateDir= --mirror --quiet -- #{Process.quote(git_url)} #{Process.quote(destination)}"
      end
    end

    private def fetch_repository
      git_retry(err: "Failed to update #{git_url}") do
        # A moved tag must update in the mirror so a locked tree checksum can
        # detect the changed source instead of continuing to trust stale data.
        run "git fetch --all --quiet --force"
      end
    end

    private def git_retry(err = "Failed to fetch repository", &)
      retries = 0
      loop do
        yield
        break
      rescue error : Error
        retries += 1
        next if retries < 3
        Log.debug { error }
        raise Error.new("#{err}: #{error}")
      end
    end

    private def delete_repository
      Log.debug { "rm -rf #{Process.quote(local_path)}'" }
      Shards::Helpers.rm_rf(local_path)
      @origin_url = nil
    end

    private def cloned_repository?
      Dir.exists?(local_path)
    end

    private def valid_repository?
      # A depth-one fetch can also add a missing pin to an existing mirror.
      return false if File.exists?(File.join(local_path, "shallow"))

      command = "git config --get remote.origin.mirror"
      Log.debug { command }

      output = Process.run(command, shell: true, output: :pipe, chdir: local_path) do |process|
        process.output.gets_to_end
      end

      $?.success? && output.chomp == "true"
    end

    private def origin_url
      @origin_url ||= capture("git ls-remote --get-url origin").strip
    end

    # Returns whether origin URLs have differing hosts and/or paths.
    protected def origin_changed?(url : String = origin_url) : Bool
      return false if url == git_url

      origin_parsed = parse_uri(url)
      git_parsed = parse_uri(git_url)

      (origin_parsed.host != git_parsed.host) || (origin_parsed.path != git_parsed.path)
    end

    # Parses a URI string, with additional support for ssh+git URI schemes.
    private def parse_uri(raw_uri)
      # Need to check for file URIs early, otherwise generic parsing will fail on a colon.
      if path = raw_uri.lchop?("file://")
        return URI.new(scheme: "file", path: path)
      end

      # Try normal URI parsing first
      uri = URI.parse(raw_uri)
      return uri if uri.absolute? && !uri.opaque?

      # Otherwise, assume and attempt to parse the scp-style ssh URIs
      host, _, path = raw_uri.partition(':')

      if host.includes?('@')
        user, _, host = host.partition('@')
      end

      # Normalize leading slash, matching URI parsing
      unless path.starts_with?('/')
        path = '/' + path
      end

      URI.new(scheme: "ssh", host: host, path: path, user: user)
    end

    private def file_exists?(ref : GitRef, path : String) : Bool
      files = capture("git ls-tree -r --full-tree --name-only -- #{Process.quote(ref.to_git_ref)} #{Process.quote(path)}")
      !files.strip.empty?
    end

    private def capture(command, path = local_path)
      run(command, capture: true, path: path) || raise Error.new("Failed to capture Git output")
    end

    private def run(command, path = local_path, capture = false, env : Process::Env = nil, input : Process::Stdio = Process::Redirect::Close)
      if Shards.local? && !Dir.exists?(path)
        dependency_name = File.basename(path, ".git")
        raise Error.new("Missing repository cache for #{dependency_name.inspect}. Please run without --local to fetch it.")
      end
      run_in_folder(command, path, capture, env, input)
    end

    # Chdir to a folder and run command.
    # Runs in current folder if `path` is nil.
    private def run_in_folder(command, path : String? = nil, capture = false, env : Process::Env = nil, input : Process::Stdio = Process::Redirect::Close)
      unless GitResolver.has_git_command?
        raise Error.new("Error missing git command line tool. Please install Git first!")
      end

      Log.debug { command }

      output = capture ? IO::Memory.new : Process::Redirect::Close
      error = IO::Memory.new
      status = Process.run(command, shell: true, env: env, input: input, output: output, error: error, chdir: path)

      if status.success?
        output.to_s if capture
      else
        str = error.to_s
        if str.starts_with?("error: ") && (idx = str.index('\n'))
          message = str[7...idx]
          raise Error.new("Failed #{command} (#{message}). Maybe a commit, branch or file doesn't exist?")
        else
          raise Error.new("Failed #{command}.\n#{str}")
        end
      end
    end

    def report_version(version : Version) : String
      git_version = parse_git_version(version)
      if commit = git_version.commit
        "#{git_version.value} at #{commit[0...7]}"
      else
        version.value
      end
    end

    register_resolver "git", GitResolver
    register_resolver "github", GitResolver
    register_resolver "gitlab", GitResolver
    register_resolver "bitbucket", GitResolver
    register_resolver "codeberg", GitResolver
  end
end
