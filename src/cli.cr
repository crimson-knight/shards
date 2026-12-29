require "option_parser"
require "./commands/*"
require "./mcp/compliance_server"

module Shards
  BUILTIN_COMMANDS = %w[
    build
    run
    cache
    check
    diff
    init
    install
    list
    lock
    outdated
    prune
    update
    version
    run-script
    ai-docs
    docs
    sbom
    mcp
    audit
    licenses
    policy
    compliance-report
    mcp-server
    assistant
  ]

  def self.display_help_and_exit(opts)
    puts <<-HELP
      minecart [<options>...] [<command>]

      Minecart was formerly distributed as shards-alpha and is drop-in compatible with stock shards.

      Commands:
          build [<targets>] [<build_options>]  - Build the specified <targets> in `bin` path, all build_options are delegated to `crystal build`.
          cache [status|clear]                 - Show the size of the source trees kept in the cache, or remove them.
          check                                - Verify all dependencies are installed.
          diff [--from=REF] [--to=REF] [--format=FORMAT]    - Show dependency changes between lockfile states.
          init                                 - Initialize a `shard.yml` file.
          install                              - Install dependencies, creating or using the `shard.lock` file.
          list [--tree]                        - List installed dependencies.
          lock [--update] [--rekey] [--update-checksums] [<shards>...] - Lock dependencies without installing; `--update-checksums` upgrades verified legacy checksums to sha256-v2, `--rekey` re-records sha256-v2 checksums from current sources.
          outdated [--pre]                     - List dependencies that are outdated.
          prune                                - Remove unused dependencies from `lib` folder.
          run [<target>] [<options>]           - Build and run specified target
          update [<shards>...]                 - Update dependencies and `shard.lock`.
          version [<path>]                     - Print the current version of the shard.
          run-script [<shards>...]             - Run pending postinstall scripts.
          ai-docs [status|diff|reset|update|merge-mcp]  - Manage AI documentation from dependencies.
          docs [--serve] [<crystal_docs_options>]  - Generate themed docs with AI assistant buttons, or serve them and show changes on refresh (`minecart docs --help`).
          sbom [--format=spdx|cyclonedx] [--output=FILE]  - Generate Software Bill of Materials.
          mcp [status|start|stop|restart|logs]           - Manage MCP server lifecycle.
          audit [options]                                 - Audit dependencies for known vulnerabilities.
          licenses [options]                               - List dependency licenses and check compliance.
          policy [check|init|show]                         - Manage dependency policies.
          compliance-report [<options>]                      - Generate supply chain compliance report.
          mcp-server [--interactive]                              - Start MCP compliance server for AI agents (audit, licenses, policy, etc.).
          assistant [init|update|status|remove] [options]        - Manage Claude Code assistant configuration (skills, agents, settings).

      General options:
      HELP
    puts opts
    exit
  end

  def self.run
    reject_verification_bypass_flags

    display_help = false

    OptionParser.parse(cli_options) do |opts|
      path = Dir.current

      opts.on("--no-color", "Disable colored output.") { self.colors = false }
      opts.on("--version", "Print the Minecart version.") do
        STDOUT << version_string << '\n'
        exit
      end
      opts.on("--strict-pinning", "Treat unpinned root dependencies as errors.") { self.strict_pinning = true }
      opts.on("--frozen", "Strictly installs locked versions from shard.lock.") do
        self.frozen = true
      end
      opts.on("--allow-missing-checksums", "Installs shard.lock entries that have no checksum by trusting their current source. A checksum that does not match still fails.") do
        self.allow_missing_checksums = true
      end
      opts.on("--without-development", "Does not install development dependencies.") do
        self.with_development = false
      end
      opts.on("--production", "same as `--frozen --without-development`") do
        self.frozen = true
        self.with_development = false
      end
      opts.on("--skip-postinstall", "Does not run postinstall of dependencies") do
        self.skip_postinstall = true
      end
      opts.on("--skip-executables", "Does not install executables") do
        self.skip_executables = true
      end
      opts.on("--skip-ai-docs", "Does not install AI documentation from dependencies") do
        self.skip_ai_docs = true
      end
      opts.on("--skip-ai-assistant", "Skip AI assistant auto-configuration") do
        self.skip_ai_assistant = true
      end
      opts.on("--local", "Don't update remote repositories, use the local cache only.") { self.local = true }
      opts.on("--jobs=N", "Number of repository downloads to perform in parallel (default: 8). Currently only for git.") { |job_count| self.jobs = job_count.to_i }
      # TODO: remove in the future
      opts.on("--ignore-crystal-version", "Has no effect. Kept for compatibility, to be removed in the future.") { }
      opts.on("-v", "--verbose", "Increase the log verbosity, printing all debug statements.") { set_debug_log_level }
      opts.on("-q", "--quiet", "Decrease the log verbosity, printing only warnings and errors.") { set_warning_log_level }
      opts.on("-h", "--help", "Print usage synopsis.") { display_help = true }

      opts.unknown_args do |args, options|
        command = args[0]? || DEFAULT_COMMAND

        if BUILTIN_COMMANDS.includes?(command)
          if display_help && !{"docs", "mcp-server", "assistant"}.includes?(command)
            display_help_and_exit(opts)
          end

          # `cache` takes no arguments of its own after `--`, so it refuses them.
          args += options if command == "cache"
          run_builtin(command, path, args, options, display_help)
        else
          program_name = "shards-#{command}"
          if program_path = Process.find_executable(program_name)
            run_shards_subcommand(program_path, cli_options)
          else
            display_help_and_exit(opts)
          end
        end

        exit
      end
    end
  end

  private def self.run_sbom(path : String, args : Array(String)) : Nil
    sbom_format = "spdx"
    sbom_output = nil : String?
    sbom_include_dev = false
    args[1..-1].each do |arg|
      case arg
      when .starts_with?("--format=") then sbom_format = arg.split("=", 2).last
      when .starts_with?("--output=") then sbom_output = arg.split("=", 2).last
      when "--include-dev"            then sbom_include_dev = true
      end
    end
    # Routing follows the effective destination, including SHARDS_OPTS.
    CLI_LOG_BACKEND.io = STDERR if sbom_output == "/dev/stdout"
    Commands::SBOM.run(path, sbom_format, sbom_output, sbom_include_dev)
  end

  private def self.run_audit(path : String, args : Array(String)) : Nil
    audit_format = "terminal"
    audit_severity : String? = nil
    audit_ignore_ids = [] of String
    audit_ignore_file : String? = nil
    audit_fail_above : String? = nil
    audit_offline = false
    audit_update_db = false
    args[1..-1].each do |arg|
      case arg
      when .starts_with?("--format=")      then audit_format = arg.split("=", 2).last
      when .starts_with?("--severity=")    then audit_severity = arg.split("=", 2).last
      when .starts_with?("--ignore=")      then audit_ignore_ids = arg.split("=", 2).last.split(",")
      when .starts_with?("--ignore-file=") then audit_ignore_file = arg.split("=", 2).last
      when .starts_with?("--fail-above=")  then audit_fail_above = arg.split("=", 2).last
      when "--offline"                     then audit_offline = true
      when "--update-db"                   then audit_update_db = true
      end
    end
    Commands::Audit.run(path, audit_format, audit_severity, audit_ignore_ids,
      audit_ignore_file, audit_fail_above, audit_offline, audit_update_db)
  end

  private def self.run_licenses(path : String, args : Array(String)) : Nil
    lic_format = "terminal"
    lic_policy : String? = nil
    lic_check = false
    lic_include_dev = false
    lic_detect = false
    args[1..-1].each do |arg|
      case arg
      when .starts_with?("--format=") then lic_format = arg.split("=", 2).last
      when .starts_with?("--policy=") then lic_policy = arg.split("=", 2).last
      when "--check"                  then lic_check = true
      when "--include-dev"            then lic_include_dev = true
      when "--detect"                 then lic_detect = true
      end
    end
    Commands::Licenses.run(path, lic_format, lic_policy, lic_check, lic_include_dev, lic_detect)
  end

  private def self.run_builtin(command : String, path : String, args : Array(String), options : Array(String), display_help : Bool) : Nil
    case command
    when "build"
      targets, build_options = parse_args(args[1..-1])
      check_and_install_dependencies(path)
      Commands::Build.run(path, targets, build_options)
    when "run"
      targets, run_options = parse_args(args[1..-1])
      check_and_install_dependencies(path)
      Commands::Run.run(path, targets, run_options, options)
    when "check"
      Commands::Check.run(path)
    when "init"
      Commands::Init.run(path)
    when "install"
      Commands::Install.run(path)
    when "list"
      Commands::List.run(path, tree: args.includes?("--tree"))
    when "lock"
      Commands::Lock.run(
        path,
        args[1..-1].reject(&.starts_with?("--")),
        print: args.includes?("--print"),
        update: args.includes?("--update"),
        rekey: args.includes?("--rekey"),
        update_checksums: args.includes?("--update-checksums")
      )
    when "outdated"
      Commands::Outdated.run(
        path,
        prereleases: args.includes?("--pre")
      )
    when "prune"
      Commands::Prune.run(path)
    when "update"
      Commands::Update.run(
        path,
        args[1..-1].reject(&.starts_with?("--"))
      )
    else
      run_project_command(command, path, args, display_help)
    end
  end

  private def self.run_project_command(command : String, path : String, args : Array(String), display_help : Bool) : Nil
    case command
    when "version"
      Commands::Version.run(args[1]? || path)
    when "run-script"
      Commands::RunScript.run(
        path,
        args[1..-1].reject(&.starts_with?("--"))
      )
    when "ai-docs"
      Commands::AIDocs.run(
        path,
        args[1..-1].reject(&.starts_with?("--"))
      )
    when "docs"
      docs_args = args[1..-1]
      docs_args << "--help" if display_help
      Commands::Docs.run(path, docs_args, STDOUT)
    when "mcp"
      Commands::MCP.run(
        path,
        args[1..-1]
      )
    when "cache"
      Commands::Cache.run(path, args[1..-1])
    when "sbom"     then run_sbom(path, args)
    when "audit"    then run_audit(path, args)
    when "licenses" then run_licenses(path, args)
    else
      run_reporting_or_assistant_command(command, path, args, display_help)
    end
  end

  private def self.run_reporting_or_assistant_command(command : String, path : String, args : Array(String), display_help : Bool) : Nil
    case command
    when "policy"
      Commands::Policy.run(path, args[1..-1])
    when "compliance-report"
      Commands::ComplianceReport.run(path, args[1..-1])
    when "diff"
      Commands::Diff.run(path, args[1..-1])
    when "mcp-server"
      mcp_args = args[1..-1]
      mcp_args << "--help" if display_help
      ComplianceMCPServer.run(path, mcp_args)
    when "assistant"
      assistant_args = args[1..-1]
      if display_help
        assistant_args << "--help"
      end
      Commands::Assistant.run(path, assistant_args)
    else
      raise Error.new("BUG: unknown command #{command}")
    end
  end

  private def self.reject_verification_bypass_flags
    option = ARGV.find do |arg|
      arg == "--skip-verify" || arg.starts_with?("--skip-verify=") ||
        arg == "--checksum-warn" || arg.starts_with?("--checksum-warn=")
    end
    if option
      raise Error.new("#{option} is no longer supported; checksum verification always fails closed")
    end
  end

  def self.cli_options
    shards_opts : Array(String)
    {% if compare_versions(Crystal::VERSION, "1.0.0-0") > 0 %}
      shards_opts = Process.parse_arguments(ENV.fetch("SHARDS_OPTS", ""))
    {% else %}
      shards_opts = ENV.fetch("SHARDS_OPTS", "").split
    {% end %}
    ARGV.dup.concat(shards_opts)
  end

  def self.run_shards_subcommand(process_name, args)
    Process.exec(
      command: process_name,
      args: args[1..],
    )
  end

  def self.parse_args(args)
    targets = [] of String
    options = [] of String

    args.each do |arg|
      if arg.starts_with?('-')
        options << arg
      else
        targets << arg
      end
    end

    {targets, options}
  end

  def self.check_and_install_dependencies(path)
    Commands::Check.run(path)
  rescue
    Commands::Install.run(path)
  end
end

{% if flag?(:shards_alpha_alias) %}
  unless ENV["MINECART_NO_DEPRECATION"]? == "1"
    STDERR.puts "shards-alpha is now minecart; this alias will be removed in a future release"
  end
{% end %}

begin
  Shards.run
rescue ex : OptionParser::InvalidOption
  Shards::Log.fatal(exception: ex) { ex.message }
  exit 1
rescue ex : Shards::ParseError
  ex.to_s(STDERR)
  exit 1
rescue Shards::PinningError
  exit 1
rescue ex : Shards::Error
  Shards::Log.error(exception: ex) { ex.message }
  exit 1
end
