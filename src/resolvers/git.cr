require "uri"
require "./resolver"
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
      update_local_cache
      ref = git_ref(version)

      if file_exists?(ref, SPEC_FILENAME)
        capture("git show --end-of-options #{Process.quote("#{ref.to_git_ref}:#{SPEC_FILENAME}")} --")
      else
        Log.debug { "Missing \"#{SPEC_FILENAME}\" for #{name.inspect} at #{ref}" }
        nil
      end
    end

    private def spec_at_ref(ref : GitRef, commit) : Spec
      update_local_cache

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
      update_local_cache
      ref ||= GitHeadRef.new
      begin
        commit = commit_sha1_at(ref)
      rescue Error
        raise Error.new "Could not find #{ref.full_info} for shard #{name.inspect} in the repository #{source}"
      end

      spec = spec_at_ref(ref, commit)
      Version.new "#{spec.version.value}+git.commit.#{commit}"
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
      capture("git tag --list #{GitResolver.git_column_never}")
        .lines
        .compact_map { |tag| Version.new($1) if tag =~ VERSION_TAG }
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
      update_local_cache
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
        @locked_version = version if match[2].bytesize == 40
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
    end

    # Returns the locked candidate without looking up a branch tip or tags
    # that a single-commit cache intentionally lacks.
    def versions_for(req : Requirement) : Array(Version)
      return super unless locked = @locked_version

      unless Dependency.new(name, self, req).matches?(locked)
        raise LockConflict.new("#{name} requirements changed")
      end
      [locked]
    end

    def update_local_cache
      if locked = @locked_version
        return if @updated_cache
        cache_locked_commit(locked)
        @updated_cache = true
        return
      end

      if cloned_repository? && origin_changed?
        delete_repository
        @updated_cache = false
      end

      return if Shards.local? || @updated_cache
      Log.info { "Fetching #{git_url}" }

      if cloned_repository?
        refresh_mirror
      else
        mirror_repository
      end

      @updated_cache = true
    end

    private def cache_locked_commit(version : Version) : Nil
      ref = git_ref(version)
      target = ref.to_git_ref
      cached = false
      if cloned_repository?
        if locked_origin_matches?
          cached = Process.run("git", ["cat-file", "-e", "--", "#{target}^{commit}"], chdir: local_path).success?
          return if cached && (Shards.local? || ref.is_a?(GitCommitRef))
        elsif !Shards.local?
          delete_repository
        end
      end

      if Shards.local?
        @origin_url = nil
        raise Error.new("Missing repository cache for #{name.inspect}. Please run without --local to fetch it.")
      end

      Log.info { "Fetching #{git_url}" }
      unless cloned_repository?
        run_in_folder "git init --bare --quiet --template= -- #{Process.quote(local_path)}"
        run "git config core.askPass true"
        run "git config -- remote.origin.url #{Process.quote(git_url)}"
      end

      fetch_locked_ref(target, ref.is_a?(GitTagRef), cached)
    end

    private def fetch_locked_ref(target : String, tag : Bool, cached : Bool) : Nil
      # A complete mirror stays complete: a pin missing from it is fetched with
      # its history, so a later `update` or lockless install still refreshes it
      # in place instead of cloning it again. Any other cache fetches the pin
      # alone.
      depth = valid_repository? ? "" : "--depth 1 "
      if tag
        # Repeating a depth-one fetch can resend an annotated tag and turn
        # a complete mirror shallow. Compare the tag objects before fetching.
        if cached
          current = capture("git rev-parse --verify --end-of-options #{Process.quote(target)} --").chomp
          remote = capture("git ls-remote --refs -- origin #{Process.quote(target)}").chomp
          return if remote == "#{current}\t#{target}"
        end
        run "git fetch --quiet --no-tags #{depth}--force -- origin #{Process.quote("#{target}:#{target}")}"
      else
        # Keep every pin reachable across lock changes and Git garbage collection.
        run "git fetch --quiet --no-tags #{depth}-- origin #{Process.quote("#{target}:refs/minecart/#{target}")}"
      end
    rescue ex : Error
      Log.debug { ex }
      host = parse_uri(git_url).host || "localhost"
      Log.warn { "Could not fetch the locked commit for #{name} from #{host}. Falling back to a full mirror." }
      refresh_mirror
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

    private def refresh_mirror : Nil
      return fetch_repository if valid_repository?

      # A shallow cache can still serve offline installs while the clone runs.
      staging = File.tempname("minecart-mirror", nil, dir: File.dirname(local_path))
      previous = "#{staging}.previous"
      Dir.mkdir(staging)
      begin
        mirror_repository(staging)
        File.rename(local_path, previous)
        begin
          File.rename(staging, local_path)
        rescue ex : File::Error
          File.rename(previous, local_path)
          raise ex
        end
        @origin_url = nil
        Shards::Helpers.rm_rf(previous)
      ensure
        Shards::Helpers.rm_rf(staging) if Dir.exists?(staging)
      end
    end

    private def mirror_repository(destination : String = local_path) : Nil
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

    private def run(command, path = local_path, capture = false, env : Process::Env = nil)
      if Shards.local? && !Dir.exists?(path)
        dependency_name = File.basename(path, ".git")
        raise Error.new("Missing repository cache for #{dependency_name.inspect}. Please run without --local to fetch it.")
      end
      run_in_folder(command, path, capture, env)
    end

    # Chdir to a folder and run command.
    # Runs in current folder if `path` is nil.
    private def run_in_folder(command, path : String? = nil, capture = false, env : Process::Env = nil)
      unless GitResolver.has_git_command?
        raise Error.new("Error missing git command line tool. Please install Git first!")
      end

      Log.debug { command }

      output = capture ? IO::Memory.new : Process::Redirect::Close
      error = IO::Memory.new
      status = Process.run(command, shell: true, env: env, output: output, error: error, chdir: path)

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
