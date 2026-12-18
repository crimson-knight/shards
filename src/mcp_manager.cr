require "json"
require "./config"

{% if flag?(:win32) %}
  lib LibC
    fun GetHandleInformation(handle : HANDLE, flags : DWORD*) : BOOL
    fun SetHandleInformation(handle : HANDLE, mask : DWORD, flags : DWORD) : BOOL
  end
{% end %}

module Shards
  class MCPManager
    Log = ::Log.for("shards.mcp")

    MCP_SHARDS_CONFIG    = ".mcp-shards.json"
    RUNTIME_SUBDIRECTORY = "mcp"
    STATE_FILE           = "servers.json"
    BIN_DIR              = "bin"

    struct ServerConfig
      getter name : String
      getter command : String?
      getter args : Array(String)
      getter crystal_main : String?
      getter transport : String
      getter env : Hash(String, String)

      def initialize(@name, @command, @args, @crystal_main, @transport, @env)
      end
    end

    struct ServerState
      include JSON::Serializable

      property name : String
      property pid : Int64
      property transport : String
      property port : Int32?
      property log_file : String
      property command : String
      property args : Array(String)
      property started_at : String

      def initialize(@name, @pid, @transport, @port, @log_file, @command, @args, @started_at)
      end
    end

    struct StateFile
      include JSON::Serializable

      property version : String = "1.0"
      property servers : Hash(String, ServerState) = {} of String => ServerState

      def initialize
      end
    end

    getter path : String

    def initialize(@path : String)
    end

    def start(name : String? = nil)
      configs = load_configs
      raise Error.new("No MCP servers configured. Ensure .mcp-shards.json exists.") if configs.empty?

      targets = resolve_targets(configs, name)
      state = load_state

      targets.each do |config|
        key = sanitize_name(config.name)
        if existing = state.servers[key]?
          if process_alive?(existing.pid)
            Log.info { "Server #{config.name} is already running (PID #{existing.pid})" }
            next
          end
          remove_server_input(key)
          state.servers.delete(key)
        end

        start_server(config, state)
      end

      save_state(state)
    end

    def stop(name : String? = nil)
      configs = load_configs
      raise Error.new("No MCP servers configured. Ensure .mcp-shards.json exists.") if configs.empty?

      targets = resolve_targets(configs, name)
      state = load_state

      targets.each do |config|
        key = sanitize_name(config.name)
        entry = state.servers[key]?
        unless entry
          Log.info { "Server #{config.name} is not running" }
          next
        end

        stop_server(entry)
        state.servers.delete(key)
      end

      save_state(state)
    end

    def restart(name : String? = nil)
      configs = load_configs
      raise Error.new("No MCP servers configured. Ensure .mcp-shards.json exists.") if configs.empty?

      targets = resolve_targets(configs, name)
      state = load_state

      targets.each do |config|
        key = sanitize_name(config.name)
        if entry = state.servers[key]?
          stop_server(entry)
          state.servers.delete(key)
        end

        start_server(config, state)
      end

      save_state(state)
    end

    struct ServerStatusInfo
      getter name : String
      # Returns whether the server was running at the last status check.
      getter? running : Bool

      # Retains the existing status reader for callers of the original API.
      def running : Bool
        running?
      end

      getter pid : Int64?
      getter transport : String
      getter started_at : Time?

      def initialize(@name, @running, @pid, @transport, @started_at)
      end
    end

    def status : Array(ServerStatusInfo)
      configs = load_configs
      return [] of ServerStatusInfo if configs.empty?

      state = load_state
      stale_cleaned = false

      results = configs.map do |config|
        key = sanitize_name(config.name)
        if entry = state.servers[key]?
          if process_alive?(entry.pid)
            started = Time.parse_iso8601(entry.started_at) rescue nil
            ServerStatusInfo.new(config.name, true, entry.pid, entry.transport, started)
          else
            remove_server_input(key)
            state.servers.delete(key)
            stale_cleaned = true
            ServerStatusInfo.new(config.name, false, nil, config.transport, nil)
          end
        else
          ServerStatusInfo.new(config.name, false, nil, config.transport, nil)
        end
      end

      save_state(state) if stale_cleaned
      results
    end

    def logs(name : String, follow : Bool = true, lines : Int32 = 20)
      configs = load_configs
      raise Error.new("No MCP servers configured.") if configs.empty?

      config = resolve_single(configs, name)
      key = sanitize_name(config.name)
      log_path = File.join(runtime_directory, "#{key}.log")

      unless File.exists?(log_path)
        raise Error.new("No log file found for #{config.name}. Has the server been started?")
      end

      print_last_lines(log_path, lines)

      if follow
        last_size = File.size(log_path)
        loop do
          sleep 0.5.seconds
          current_size = File.size(log_path)
          if current_size > last_size
            File.open(log_path) do |log_file|
              log_file.seek(last_size)
              while line = log_file.gets
                puts line
              end
            end
            last_size = current_size
          end
        end
      end
    end

    # --- Config loading ---

    def load_configs : Array(ServerConfig)
      config_path = File.join(path, MCP_SHARDS_CONFIG)
      return [] of ServerConfig unless File.exists?(config_path)

      json = JSON.parse(File.read(config_path))
      servers = json["mcpServers"]?.try(&.as_h?) || return [] of ServerConfig

      servers.compact_map do |name, entry|
        h = entry.as_h? || next

        command = h["command"]?.try(&.as_s?)
        crystal_main = h["crystal_main"]?.try(&.as_s?)
        next unless command || crystal_main

        args = h["args"]?.try(&.as_a?.try(&.map(&.as_s))) || [] of String

        transport = if h["transport"]?.try(&.as_s?) == "sse" || h["url"]?
                      "sse"
                    else
                      "stdio"
                    end

        env = {} of String => String
        if env_hash = h["env"]?.try(&.as_h?)
          env_hash.each do |k, v|
            env[k] = v.as_s? || v.to_s
          end
        end

        ServerConfig.new(name, command, args, crystal_main, transport, env)
      end
    end

    # --- State persistence ---

    private def state_path : String
      File.join(runtime_directory, STATE_FILE)
    end

    private def runtime_directory : String
      File.join(Shards.state_directory_path(path), RUNTIME_SUBDIRECTORY)
    end

    private def load_state : StateFile
      return StateFile.new unless File.exists?(state_path)
      StateFile.from_json(File.read(state_path))
    rescue JSON::ParseException
      StateFile.new
    end

    private def save_state(state : StateFile)
      dir = runtime_directory
      Dir.mkdir_p(dir) unless Dir.exists?(dir)
      File.write(state_path, state.to_pretty_json + "\n")
    end

    # --- Process lifecycle ---

    # CreateProcess inherits every inheritable handle, including a caller's
    # capture pipes, even when the child's output is redirected to a log.
    # Keep the original pipe private until the server has been spawned.
    private def with_private_pipe(stream : IO::FileDescriptor, & : -> Process) : Process
      {% if flag?(:win32) %}
        handle = LibC::HANDLE.new(stream.fd)
        return yield unless LibC.GetFileType(handle) == LibC::FILE_TYPE_PIPE
        if LibC.GetHandleInformation(handle, out flags) == 0
          raise IO::Error.from_winerror("GetHandleInformation")
        end
        inherit = 1_u32 # HANDLE_FLAG_INHERIT
        return yield if (flags & inherit).zero?
        if LibC.SetHandleInformation(handle, inherit, 0_u32) == 0
          raise IO::Error.from_winerror("SetHandleInformation")
        end
        begin
          yield
        ensure
          if LibC.SetHandleInformation(handle, inherit, inherit) == 0
            Log.warn(exception: IO::Error.from_winerror("SetHandleInformation")) { "Could not restore output pipe inheritance" }
          end
        end
      {% else %}
        yield
      {% end %}
    end

    # Windows exposes an append-only input file in place of a Unix FIFO.
    # Its reader owns the only pipe writer and exits with the managed server.
    private def with_server_input(transport : String, runtime_dir : String, key : String, & : IO::FileDescriptor | Process::Redirect -> Process) : Process
      return yield Process::Redirect::Close unless transport == "stdio"

      {% if flag?(:win32) %}
        executable = Process.executable_path || raise Error.new("Missing Minecart executable path")
        endpoint = File.join(runtime_dir, "#{key}.stdin")
        IO.pipe(read_blocking: true, write_blocking: true) do |reader, writer|
          File.delete?(endpoint)
          server = yield reader
          begin
            File.open(endpoint, "w+") do |requests|
              Process.new(executable, ["--forward-mcp-input", server.pid.to_s],
                input: requests, output: writer, error: Process::Redirect::Close)
            end
          rescue ex : IO::Error
            server.terminate(graceful: false)
            server.wait
            File.delete?(endpoint)
            raise ex
          end
          server
        end
      {% else %}
        fifo = create_stdio_fifo(runtime_dir, key)
        begin
          yield fifo
        ensure
          fifo.close
        end
      {% end %}
    end

    private def start_server(config : ServerConfig, state : StateFile)
      key = sanitize_name(config.name)
      runtime_dir = runtime_directory
      Dir.mkdir_p(runtime_dir) unless Dir.exists?(runtime_dir)

      # Determine command
      cmd, cmd_args = resolve_command(config)

      # Truncate log file
      log_path = File.join(runtime_dir, "#{key}.log")
      Log.info { "Starting #{config.name}: #{cmd} #{cmd_args.join(' ')}" }

      env = config.env.empty? ? nil : config.env
      process = File.open(log_path, "w") do |log_file|
        with_private_pipe(STDOUT) do
          with_private_pipe(STDERR) do
            with_server_input(config.transport, runtime_dir, key) do |input_io|
              Process.new(
                cmd,
                args: cmd_args,
                input: input_io,
                output: log_file,
                error: log_file,
                env: env,
                chdir: path
              )
            end
          end
        end
      end

      entry = ServerState.new(
        name: config.name,
        pid: process.pid.to_i64,
        transport: config.transport,
        port: nil,
        log_file: File.join(Shards.state_directory_path(path), RUNTIME_SUBDIRECTORY, "#{key}.log"),
        command: cmd,
        args: cmd_args,
        started_at: Time.utc.to_rfc3339
      )

      state.servers[key] = entry
      Log.info { "Started #{config.name} (PID #{process.pid})" }
    end

    # Keep the state entry available for retry if removing its input fails.
    private def remove_server_input(key : String) : Nil
      File.delete?(File.join(runtime_directory, "#{key}.stdin"))
    end

    private def stop_server(entry : ServerState)
      pid = entry.pid
      key = sanitize_name(entry.name)
      unless process_alive?(pid)
        remove_server_input(key)
        return
      end

      Log.info { "Stopping #{entry.name} (PID #{pid})..." }

      request_stop(pid)

      # Wait up to 5 seconds
      50.times do
        break unless process_alive?(pid)
        sleep 0.1.seconds
      end

      # Force kill if still alive
      if process_alive?(pid)
        Log.warn { "Server #{entry.name} did not stop gracefully, forcing it to stop" }
        force_stop(pid)
        sleep 0.2.seconds
      end

      remove_server_input(key)

      Log.info { "Stopped #{entry.name}" }
    end

    private def process_alive?(pid : Int64) : Bool
      Process.exists?(pid)
    end

    # Asks the server to exit: SIGTERM on POSIX; Windows has no signals, so taskkill.
    private def request_stop(pid : Int64) : Nil
      {% if flag?(:win32) %}
        Process.run("taskkill", ["/PID", pid.to_s, "/T"])
      {% else %}
        Process.signal(Signal::TERM, pid)
      {% end %}
    rescue RuntimeError | IO::Error
      # The process already exited.
    end

    private def force_stop(pid : Int64) : Nil
      {% if flag?(:win32) %}
        Process.run("taskkill", ["/PID", pid.to_s, "/T", "/F"])
      {% else %}
        Process.signal(Signal::KILL, pid)
      {% end %}
    rescue RuntimeError | IO::Error
      # The process already exited.
    end

    # Creates a FIFO (named pipe) for a stdio server's stdin.
    # The FIFO is opened read+write so reads block instead of returning EOF,
    # keeping the server alive after the parent process exits.
    private def create_stdio_fifo(runtime_dir : String, key : String) : File
      fifo_path = File.join(runtime_dir, "#{key}.stdin")
      File.delete(fifo_path) if File.exists?(fifo_path)

      status = Process.run("mkfifo", [fifo_path])
      raise Error.new("Failed to create FIFO at #{fifo_path}") unless status.success?

      File.open(fifo_path, "r+")
    end

    # --- Build ---

    private def resolve_command(config : ServerConfig) : {String, Array(String)}
      if crystal_main = config.crystal_main
        binary = build_crystal_main(config.name, crystal_main)
        {binary, config.args}
      elsif cmd = config.command
        {cmd, config.args}
      else
        raise Error.new("Server #{config.name} has no command or crystal_main")
      end
    end

    private def build_crystal_main(name : String, source : String) : String
      key = sanitize_name(name)
      bin_dir = File.join(runtime_directory, BIN_DIR)
      Dir.mkdir_p(bin_dir) unless Dir.exists?(bin_dir)
      binary = File.join(bin_dir, key)
      source_path = File.join(path, source)

      unless File.exists?(source_path)
        raise Error.new("Crystal source not found: #{source}")
      end

      # Skip rebuild if binary is newer than source
      if File.exists?(binary) && File.info(binary).modification_time > File.info(source_path).modification_time
        Log.info { "Binary for #{name} is up to date" }
        return binary
      end

      Log.info { "Building #{name} from #{source}..." }

      args = ["build", "-o", binary, source_path]
      error = IO::Memory.new
      status = Process.run(Shards.crystal_bin, args: args, output: Process::Redirect::Inherit, error: error, chdir: path)

      unless status.success?
        raise Error.new("Failed to build #{name}:\n#{error}")
      end

      binary
    end

    # --- Name resolution ---

    private def resolve_targets(configs : Array(ServerConfig), name : String?) : Array(ServerConfig)
      return configs unless name

      [resolve_single(configs, name)]
    end

    private def resolve_single(configs : Array(ServerConfig), name : String) : ServerConfig
      # Try exact match first
      if exact = configs.find { |config| config.name == name }
        return exact
      end

      # Try partial match (just the server part after /)
      matches = configs.select do |config|
        parts = config.name.split("/")
        parts.size > 1 && parts.last == name
      end

      case matches.size
      when 0
        raise Error.new("Unknown MCP server: #{name}")
      when 1
        matches.first
      else
        names = matches.map(&.name).join(", ")
        raise Error.new("Ambiguous server name '#{name}', matches: #{names}")
      end
    end

    # --- Helpers ---

    def sanitize_name(name : String) : String
      name.gsub("/", "--")
    end

    private def print_last_lines(path : String, count : Int32)
      lines = File.read_lines(path)
      start = {lines.size - count, 0}.max
      lines[start..].each { |line| puts line }
    end
  end
end
