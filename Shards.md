# module Shards

## Constants

- `AI_DOCS_INFO_FILENAME` = `".ai-docs-info.yml"`
- `ASSISTANT_CONFIG_FILENAME` = `".assistant-config.yml"`
- `BUILD_DATE` = `""`
- `BUILD_SHA1` = `{{ (env("SHARDS_CONFIG_BUILD_COMMIT")) || "" }}`
- `BUILTIN_COMMANDS` = `["build", "run", "cache", "check", "diff", "init", "install", "list", "lock", "outdated", "prune", "update", "version", "run-script", "ai-docs", "docs", "sbom", "mcp", "audit", "licenses", "policy", "compliance-report", "mcp-server", "assistant"] of ::String`
- `CLI_LOG_BACKEND` = `::Log::IOBackend.new(formatter: FORMATTER)`
- `DEFAULT_CACHE_TREES_MAX_DAYS` = `30_u16` -- Limits of the source trees kept in the cache (see `RemoveUnusedTrees`).
- `DEFAULT_CACHE_TREES_MAX_MB` = `5000_u32`
- `DEFAULT_COMMAND` = `"install"`
- `DEFAULT_VERSION` = `"0"`
- `FORMATTER` = `::Log::Formatter.new do |entry, io|
  message = entry.message
  package_name = entry.context[:package]?
  if @@colors
    if package_name && entry.severity <= ::Log::Severity::Debug
      ((io << "[") << (package_name.colorize(:blue)).to_s) << "] "
    end
    io << (if color = LOGGER_COLORS[entry.severity]?
      if idx = message.index(' ')
        (message[0...idx].colorize(color)).to_s + message[idx..-1]
      else
        message.colorize(color)
      end
    else
      message
    end)
  else
    (io << entry.severity.label[0]) << ": "
    if package_name && entry.severity <= ::Log::Severity::Debug
      ((io << "[") << package_name) << "] "
    end
    io << message
  end
end`
- `INSTALL_DIR` = `"lib"`
- `INSTALL_STATE_ENTRIES` = `{".shards.info", POSTINSTALL_INFO_FILENAME, INSTALLED_COPY_STATS_FILENAME, ".DS_Store"}` -- What may sit in the install directory besides installed packages: the files
- `INSTALLED_COPY_STATS_FILENAME` = `".shards.stats"`
- `LEGACY_GIT_TREE_PREFIX` = `"git-tree:"` -- Lock checksums written before sha256 for Git dependencies: Git's SHA-1 tree id.
- `LEGACY_STATE_DIRECTORY` = `".shards"`
- `LOCK_FILENAME` = `"shard.lock"`
- `Log` = `::Log.for(self)`
- `LOGGER_COLORS` = `{::Log::Severity::Error => :red, ::Log::Severity::Warn => :yellow, ::Log::Severity::Info => :green, ::Log::Severity::Debug => :light_gray}`
- `MINECART_POLICY_FILENAME` = `".minecart-policy.yml"`
- `MINECART_STATE_DIRECTORY` = `".minecart"`
- `NESTED_INSTALL_ENV_NAME` = `"MINECART_NESTED_INSTALL"`
- `OVERRIDE_FILENAME` = `"shard.override.yml"`
- `POLICY_FILENAME` = `".shards-policy.yml"`
- `POSTINSTALL_INFO_FILENAME` = `".shards.postinstall"`
- `SPEC_FILENAME` = `"shard.yml"`
- `TREE_VOLUME_PREFIX` = `{% if flag?(:darwin) %} "/Volumes" {% else %} "" {% end %}` -- The mount parent on macOS. Other systems retain the user cache by default.
- `VERSION` = `{{ (read_file("/home/runner/work/shards/shards/src/../VERSION")).chomp }}`
- `VERSION_AT_FOSSIL_COMMIT` = `/^(\d+[-.][-.a-zA-Z\d]+)\+fossil\.commit\.([0-9a-f]+)$/`
- `VERSION_AT_GIT_COMMIT` = `/^(\d+[-.][-.a-zA-Z\d]+)\+git\.commit\.([0-9a-f]+)$/`
- `VERSION_AT_HG_COMMIT` = `/^(\d+[-.][-.a-zA-Z\d]+)\+hg\.commit\.([0-9a-f]+)$/`
- `VERSION_REFERENCE` = `/^v?\d+[-.][-.a-zA-Z\d]+$/`
- `VERSION_TAG` = `/^v(\d+[-.][-.a-zA-Z\d]+)$/`

## Class Methods

### `ai_docs_info`

### `allow_missing_checksums=(allow_missing_checksums)`

Opt-out for lock entries that have no checksum. Mismatched checksums still fail.

### `allow_missing_checksums?`

Opt-out for lock entries that have no checksum. Mismatched checksums still fail.

### `bin_path`

### `bin_path=(bin_path : String)`

### `cache_path`

Resolves the active cache, honoring changes to the explicit setting.

### `cache_path=(path : String) : String`

Uses *path* for both the mirror and the source tree cache.

### `cache_trees_max_bytes`

Bytes the source trees in the cache may take together before an install
removes the least recently used ones; set in millions of bytes. Zero keeps
only the trees of the current install.

### `cache_trees_max_days`

Days a source tree in the cache may go unused before an install removes it.
Zero keeps only the trees of the current install.

### `check_and_install_dependencies(path)`

### `cli_options`

### `colors=(colors : Bool)`

### `colors?`

### `config_file_path(directory : String, minecart_name : String, legacy_name : String) : String`

Prefer Minecart-owned files when both names exist, while retaining reads
from the legacy shards-alpha filename.

### `crystal_bin`

### `crystal_bin=(crystal_bin : String)`

### `crystal_version(environment : ENV.class = ENV) : String`

Uses the version in *environment* or queries the configured compiler once.

### `crystal_version=(crystal_version : String)`

### `display_help_and_exit(opts)`

### `existing_cache_path`

The cache this run used, or the one it would use when that exists already.
Unlike `cache_path` it creates no directory and never raises, for work that
has nothing to do without a cache.

### `explicit_cache_path?(environment : ENV.class = ENV) : Bool`

Reports whether a program or the supplied *environment* selected a cache.

### `frozen=(frozen)`

### `frozen?`

### `global_override_filename(environment : ENV.class = ENV) : String | Nil`

Expands the global override path named by *environment*.

### `info`

### `install_path`

### `install_path=(install_path : String)`

### `jobs`

### `jobs=(jobs : Int32)`

### `local=(local)`

### `local?`

### `nested_install?`

Set by Minecart for an install a postinstall script runs. Only that script
and what it starts can see it, and the project's own run still checks the
project's install directory.

### `parse_args(args)`

### `postinstall_info`

### `run`

### `run_shards_subcommand(process_name, args)`

### `set_debug_log_level`

### `set_warning_log_level`

### `skip_ai_assistant=(skip_ai_assistant)`

### `skip_ai_assistant?`

### `skip_ai_docs=(skip_ai_docs)`

### `skip_ai_docs?`

### `skip_executables=(skip_executables)`

### `skip_executables?`

### `skip_postinstall=(skip_postinstall)`

### `skip_postinstall?`

### `state_directory_path(directory : String) : String`

Existing project state stays in `.shards` until a `.minecart` directory is
present. A new project starts in `.minecart`; it wins if both exist.

### `strict_pinning=(strict_pinning)`

### `strict_pinning?`

### `version_string`

### `with_development=(with_development)`

### `with_development?`

## Types

- `Shards::AIDocsInfo` (class)
- `Shards::AIDocsInstaller` (class)
- `Shards::Any` (module)
- `Shards::AssistantConfig` (module)
- `Shards::AssistantConfigInfo` (class)
- `Shards::AssistantVersions` (module)
- `Shards::Beryl` (module)
- `Shards::ChangeLogger` (class)
- `Shards::Checksum` (module)
- `Shards::ChecksumMismatch` (class)
- `Shards::ClaudeConfig` (module)
- `Shards::Command` (class)
- `Shards::Commands` (module)
- `Shards::Compliance` (module)
- `Shards::ComplianceMCPServer` (class)
- `Shards::Conflict` (class)
- `Shards::CrystalResolver` (class)
- `Shards::Dependency` (class)
- `Shards::DiffReport` (class)
- `Shards::Docs` (module)
- `Shards::EntryStat` (struct)
- `Shards::Error` (class)
- `Shards::FossilBranchRef` (struct)
- `Shards::FossilCommitRef` (struct)
- `Shards::FossilRef` (struct)
- `Shards::FossilResolver` (class)
- `Shards::FossilTagRef` (struct)
- `Shards::FossilTrunkRef` (struct)
- `Shards::GitBranchRef` (struct)
- `Shards::GitCommitRef` (struct)
- `Shards::GitHeadRef` (struct)
- `Shards::GitRef` (struct)
- `Shards::GitResolver` (class)
- `Shards::GitTagRef` (struct)
- `Shards::HandProjectLockToScript` (class)
- `Shards::Helpers` (module)
- `Shards::HgBookmarkRef` (struct)
- `Shards::HgBranchRef` (struct)
- `Shards::HgCommitRef` (struct)
- `Shards::HgCurrentRef` (struct)
- `Shards::HgRef` (struct)
- `Shards::HgResolver` (class)
- `Shards::HgTagRef` (struct)
- `Shards::IgnoreRule` (struct)
- `Shards::Info` (class)
- `Shards::InstalledCopyChangedByScript` (class)
- `Shards::InstalledCopyDigests` (module)
- `Shards::InstalledCopyModified` (class)
- `Shards::InstalledCopyStats` (class)
- `Shards::InstallScopedMemo(V)` (class)
- `Shards::InvalidLock` (class)
- `Shards::KeepGeneratedAIDocsOutOfGitStatus` (class)
- `Shards::LibEntryAddedByScript` (class)
- `Shards::LicensePolicy` (class)
- `Shards::LicenseScanner` (class)
- `Shards::Lock` (class)
- `Shards::LockConflict` (class)
- `Shards::LockfileDiffer` (class)
- `Shards::MCPManager` (class)
- `Shards::MissingLockChecksum` (class)
- `Shards::MolinilloSolver` (class)
- `Shards::Override` (class)
- `Shards::Package` (class)
- `Shards::PackageContents` (module)
- `Shards::PackageScanResult` (struct)
- `Shards::ParseError` (class)
- `Shards::PathNotRemoved` (class)
- `Shards::PathResolver` (class)
- `Shards::PinningChecker` (class)
- `Shards::PinningError` (class)
- `Shards::Policy` (class)
- `Shards::PolicyChecker` (class)
- `Shards::PolicyReport` (class)
- `Shards::PostinstallInfo` (class)
- `Shards::PurlGenerator` (module)
- `Shards::Ref` (struct)
- `Shards::RemoveUnusedTrees` (class)
- `Shards::Requirement` (alias)
- `Shards::Resolver` (class)
- `Shards::Script` (module)
- `Shards::ScriptLeftPathsBehind` (class)
- `Shards::Severity` (enum)
- `Shards::SHA256Digest` (alias)
- `Shards::SPDX` (module)
- `Shards::Spec` (class)
- `Shards::StoreLocations` (class)
- `Shards::Target` (class)
- `Shards::TreeStore` (class)
- `Shards::UnlockedLibEntry` (class)
- `Shards::VerifyLibEntriesAreLocked` (class)
- `Shards::Version` (struct)
- `Shards::VersionReq` (struct)
- `Shards::Versions` (module)
- `Shards::Vulnerability` (struct)
- `Shards::VulnerabilityReport` (class)
- `Shards::VulnerabilityScanner` (class)

