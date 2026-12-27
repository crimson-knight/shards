require "./info"
require "./ai_docs_info"
require "./postinstall_info"

module Shards
  SPEC_FILENAME            = "shard.yml"
  LOCK_FILENAME            = "shard.lock"
  OVERRIDE_FILENAME        = "shard.override.yml"
  MINECART_POLICY_FILENAME = ".minecart-policy.yml"
  # Lock checksums written before sha256 for Git dependencies: Git's SHA-1 tree id.
  LEGACY_GIT_TREE_PREFIX    = "git-tree:"
  POLICY_FILENAME           = ".shards-policy.yml"
  MINECART_STATE_DIRECTORY  = ".minecart"
  LEGACY_STATE_DIRECTORY    = ".shards"
  INSTALL_DIR               = "lib"
  NESTED_INSTALL_ENV_NAME   = "MINECART_NESTED_INSTALL"
  AI_DOCS_INFO_FILENAME     = ".ai-docs-info.yml"
  POSTINSTALL_INFO_FILENAME = ".shards.postinstall"

  INSTALLED_COPY_STATS_FILENAME = ".shards.stats"

  # What may sit in the install directory besides installed packages: the files
  # Minecart itself keeps there, and the folder metadata macOS writes.
  INSTALL_STATE_ENTRIES = {".shards.info", POSTINSTALL_INFO_FILENAME, INSTALLED_COPY_STATS_FILENAME, ".DS_Store"}

  ASSISTANT_CONFIG_FILENAME = ".assistant-config.yml"

  DEFAULT_COMMAND = "install"
  DEFAULT_VERSION = "0"

  # Limits of the source trees kept in the cache (see `RemoveUnusedTrees`).
  # Cargo keeps extracted sources for a month too. One Amber app installs about
  # 1.8 GB of trees, so 5 GB holds the trees of two or three revisions of it.
  DEFAULT_CACHE_TREES_MAX_DAYS =   30_u16
  DEFAULT_CACHE_TREES_MAX_MB   = 5000_u32

  VERSION_REFERENCE        = /^v?\d+[-.][-.a-zA-Z\d]+$/
  VERSION_TAG              = /^v(\d+[-.][-.a-zA-Z\d]+)$/
  VERSION_AT_GIT_COMMIT    = /^(\d+[-.][-.a-zA-Z\d]+)\+git\.commit\.([0-9a-f]+)$/
  VERSION_AT_HG_COMMIT     = /^(\d+[-.][-.a-zA-Z\d]+)\+hg\.commit\.([0-9a-f]+)$/
  VERSION_AT_FOSSIL_COMMIT = /^(\d+[-.][-.a-zA-Z\d]+)\+fossil\.commit\.([0-9a-f]+)$/

  # The mount parent on macOS. Other systems retain the user cache by default.
  TREE_VOLUME_PREFIX = {% if flag?(:darwin) %} "/Volumes" {% else %} "" {% end %}
  @@configured_cache : String?
  @@cache_path : String?

  # Reports whether a program or the supplied *environment* selected a cache.
  def self.explicit_cache_path?(environment : ENV.class = ENV) : Bool
    # Windows can report a zero-length value as absent in the key probe.
    # Read the same value the cache candidate list uses on every platform.
    !@@configured_cache.nil? || environment["SHARDS_CACHE_PATH"]?.is_a?(String)
  end

  # Resolves the active cache, honoring changes to the explicit setting.
  def self.cache_path : String
    if configured = @@configured_cache
      return configured
    end
    return find_or_create_cache_path if explicit_cache_path?

    @@cache_path ||= find_or_create_cache_path
  end

  # Prefer Minecart-owned files when both names exist, while retaining reads
  # from the legacy shards-alpha filename.
  def self.config_file_path(directory : String, minecart_name : String, legacy_name : String) : String
    minecart_path = File.join(directory, minecart_name)
    return minecart_path if File.exists?(minecart_path)

    legacy_path = File.join(directory, legacy_name)
    return legacy_path if File.exists?(legacy_path)

    minecart_path
  end

  # Existing project state stays in `.shards` until a `.minecart` directory is
  # present. A new project starts in `.minecart`; it wins if both exist.
  def self.state_directory_path(directory : String) : String
    minecart_path = File.join(directory, MINECART_STATE_DIRECTORY)
    return minecart_path if File.exists?(minecart_path)

    legacy_path = File.join(directory, LEGACY_STATE_DIRECTORY)
    return legacy_path if File.exists?(legacy_path)

    minecart_path
  end

  # The cache this run used, or the one it would use when that exists already.
  # Unlike `cache_path` it creates no directory and never raises, for work that
  # has nothing to do without a cache.
  def self.existing_cache_path : String?
    if configured = @@configured_cache
      return configured
    end
    if path = @@cache_path
      return path unless explicit_cache_path?
    end

    list_cache_path_candidates.each do |candidate|
      return candidate if File.exists?(candidate)
      # `cache_path` would create this one and look no further.
      return if can_create_directory?(candidate)
    end
    nil
  end

  private def self.can_create_directory?(path : String) : Bool
    closest_existing = Path[path].parents.reverse_each.find { |parent| File.exists?(parent) }
    return false unless closest_existing

    File.directory?(closest_existing) && File::Info.writable?(closest_existing)
  end

  private def self.list_cache_path_candidates : Array(String)
    minecart_local_cache = File.join(Dir.current, MINECART_STATE_DIRECTORY)
    legacy_local_cache = File.join(Dir.current, LEGACY_STATE_DIRECTORY)
    local_cache = if File.exists?(minecart_local_cache)
                    minecart_local_cache
                  elsif File.exists?(legacy_local_cache)
                    legacy_local_cache
                  else
                    minecart_local_cache
                  end

    candidates = {% begin %}
      [
        ENV["SHARDS_CACHE_PATH"]?,
        {% if flag?(:windows) %}
          ENV["LOCALAPPDATA"]?.try { |dir| File.join(dir, "shards", "cache") },
          ENV["USERPROFILE"]?.try { |home| File.join(home, ".cache", "shards") },
          ENV["USERPROFILE"]?.try { |home| File.join(home, ".shards") },
        {% else %}
          ENV["XDG_CACHE_HOME"]?.try { |cache| File.join(cache, "shards") },
          ENV["HOME"]?.try { |home| File.join(home, ".cache", "shards") },
          ENV["HOME"]?.try { |home| File.join(home, ".cache", ".shards") },
        {% end %}
        local_cache,
      ]
    {% end %}

    candidates.compact.map { |candidate| File.expand_path(candidate) }
  end

  private def self.find_or_create_cache_path : String
    list_cache_path_candidates.each do |path|
      return path if File.exists?(path)

      begin
        Dir.mkdir_p(path)
        return path
      rescue File::Error
      end
    end

    raise Error.new("Failed to find or create cache directory")
  end

  # Uses *path* for both the mirror and the source tree cache.
  def self.cache_path=(path : String) : String
    @@configured_cache = path
  end

  # Days a source tree in the cache may go unused before an install removes it.
  # Zero keeps only the trees of the current install.
  def self.cache_trees_max_days : UInt16
    name = "SHARDS_CACHE_TREES_MAX_DAYS"
    text = ENV[name]?.presence
    return DEFAULT_CACHE_TREES_MAX_DAYS unless text

    text.to_u16? || raise Error.new("#{name} must be a whole number of days from 0 to #{UInt16::MAX}, not #{text.inspect}")
  end

  # Bytes the source trees in the cache may take together before an install
  # removes the least recently used ones; set in millions of bytes. Zero keeps
  # only the trees of the current install.
  def self.cache_trees_max_bytes : UInt64
    name = "SHARDS_CACHE_TREES_MAX_MB"
    text = ENV[name]?.presence
    megabytes = text ? text.to_u32? : DEFAULT_CACHE_TREES_MAX_MB
    raise Error.new("#{name} must be a whole number of megabytes from 0 to #{UInt32::MAX}, not #{text.inspect}") unless megabytes

    megabytes.to_u64 * 1_000_000
  end

  # Set by Minecart for an install a postinstall script runs. Only that script
  # and what it starts can see it, and the project's own run still checks the
  # project's install directory.
  def self.nested_install? : Bool
    ENV.has_key?(NESTED_INSTALL_ENV_NAME)
  end

  def self.install_path
    @@install_path ||= begin
      ENV.fetch("SHARDS_INSTALL_PATH") { File.join(Dir.current, INSTALL_DIR) }
    end
  end

  def self.install_path=(@@install_path : String)
  end

  def self.info
    @@info ||= Info.new
  end

  def self.bin_path
    @@bin_path ||= ENV.fetch("SHARDS_BIN_PATH") { File.join(Dir.current, "bin") }
  end

  def self.bin_path=(@@bin_path : String)
  end

  def self.crystal_bin
    @@crystal_bin ||= ENV.fetch("CRYSTAL", "crystal")
  end

  def self.crystal_bin=(@@crystal_bin : String)
  end

  # Expands the global override path named by *environment*.
  def self.global_override_filename(environment : ENV.class = ENV) : String?
    if filename = environment["SHARDS_OVERRIDE"]?
      File.expand_path(filename)
    end
  end

  # Uses the version in *environment* or queries the configured compiler once.
  def self.crystal_version(environment : ENV.class = ENV) : String
    @@crystal_version ||= begin
      version = environment["CRYSTAL_VERSION"]? || begin
        output = IO::Memory.new
        error = IO::Memory.new
        status = begin
          Process.run(crystal_bin, {"env", "CRYSTAL_VERSION"}, output: output, error: error)
        rescue ex
          raise Error.new("Could not execute '#{crystal_bin}': #{ex.message}", cause: ex)
        end
        raise Error.new("Error executing crystal:\n#{error}") unless status.success?
        output.to_s.strip
      end
      without_prerelease(version)
    end
  end

  def self.crystal_version=(@@crystal_version : String)
  end

  private def self.without_prerelease(version)
    if version =~ /^(\d+)\.(\d+)\.(\d+)([^\w]\w+)$/
      "#{$1}.#{$2}.#{$3}"
    else
      version
    end
  end

  class_property? frozen = false
  class_property? with_development = true
  class_property? local = false
  class_property? skip_postinstall = false
  class_property? skip_executables = false
  class_property? skip_ai_docs = false
  class_property? skip_ai_assistant = false
  class_property? strict_pinning = false
  # Opt-out for lock entries that have no checksum. Mismatched checksums still fail.
  class_property? allow_missing_checksums = false

  class_property jobs : Int32 = 8

  def self.ai_docs_info
    @@ai_docs_info ||= AIDocsInfo.new(
      File.join(Dir.current, ".claude", AI_DOCS_INFO_FILENAME)
    )
  end

  def self.postinstall_info
    @@postinstall_info ||= PostinstallInfo.new(
      File.join(install_path, POSTINSTALL_INFO_FILENAME)
    )
  end
end
