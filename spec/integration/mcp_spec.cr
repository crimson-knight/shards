require "./spec_helper"
require "json"

# Crystal 1.15 expands JSON::Serializable outside this file, so the nested
# value types must be visible to the generated deserializer.
struct TestMCPCommand
  include JSON::Serializable

  getter command : String
  @[JSON::Field(key: "args")]
  getter list_of_arguments : Array(String)

  def initialize(@command : String, @list_of_arguments : Array(String))
  end
end

struct TestMCPConfig
  include JSON::Serializable

  @[JSON::Field(key: "mcpServers")]
  getter servers_by_key : Hash(String, TestMCPCommand)

  def initialize(@servers_by_key : Hash(String, TestMCPCommand))
  end
end

struct TestMCPProcess
  include JSON::Serializable

  @[JSON::Field(key: "name")]
  getter server_name : String
  getter pid : UInt32
end

struct TestMCPState
  include JSON::Serializable

  getter version : String
  @[JSON::Field(key: "servers")]
  getter servers_by_key : Hash(String, TestMCPProcess)
end

private def write_mcp_shards_json(servers : Hash(String, TestMCPCommand)) : Nil
  File.write(".mcp-shards.json", TestMCPConfig.new(servers).to_pretty_json + "\n")
end

private def read_servers_json : TestMCPState
  path = File.join(Shards.state_directory_path(application_path), "mcp", "servers.json")
  TestMCPState.from_json(File.read(path))
end

private def validated_server_pid(pid : UInt32) : UInt32
  raise ArgumentError.new("Expected a positive server PID") if pid.zero?
  pid
end

private def terminate_test_server(process_id : UInt32) : Nil
  pid = validated_server_pid(process_id)
  {% if flag?(:win32) %}
    Process.run("taskkill", ["/PID", pid.to_s, "/T", "/F"])
  {% else %}
    Process.run("kill", ["-9", pid.to_s])
  {% end %}
end

private def cleanup_mcp_processes : Nil
  state_path = File.join(Shards.state_directory_path(application_path), "mcp", "servers.json")
  return unless File.exists?(state_path)
  read_servers_json.servers_by_key.each_value { |entry| terminate_test_server(entry.pid) }
end

struct ManagedPing
  include JSON::Serializable

  @jsonrpc = "2.0"
  @method = "ping"
  @params = {} of String => String
  @id : String

  def initialize(@id : String)
  end
end

struct ManagedPingReply
  include JSON::Serializable

  getter jsonrpc : String
  getter id : String
  getter result : Hash(String, String)
end

# Reads every JSON reply line in the server log, in the order written.
private def managed_reply_ids(log : String) : Array(String)
  File.read(log).lines.compact_map do |text|
    next unless text.starts_with?("{") && text.ends_with?("}")
    reply = ManagedPingReply.from_json(text)
    reply.jsonrpc.should eq("2.0")
    reply.result.empty?.should be_true
    reply.id
  end
end

# Sends one ping to the running managed server and waits until its log holds
# exactly the expected reply IDs, in order, ending with this request's reply.
private def expect_managed_ping(request_id : String, list_of_reply_ids : Array(String) = [request_id]) : Nil
  runtime = File.join(Shards.state_directory_path(application_path), "mcp")
  endpoint = File.join(runtime, "tools--compliance.stdin")
  log = File.join(runtime, "tools--compliance.log")
  File.exists?(endpoint).should be_true
  # Opening the FIFO for read/write also bounds the check if a reader died.
  mode = {{ flag?(:win32) }} ? "a" : "r+"
  File.open(endpoint, mode) do |input|
    input.puts ManagedPing.new(request_id).to_json
  end
  100_u8.times do
    reply_ids = managed_reply_ids(log)
    if reply_ids.size >= list_of_reply_ids.size
      reply_ids.should eq(list_of_reply_ids)
      return
    end
    sleep 50.milliseconds
  end
  fail "Missing managed ping response after five seconds for #{request_id.size} character ID #{request_id[0, 40]}"
end

private def leave_stale_server : String
  write_mcp_shards_json({"my_shard/expired" => TestMCPCommand.new("sleep", ["30"])})
  endpoint = File.join(Shards.state_directory_path(application_path), "mcp", "my_shard--expired.stdin")
  File.exists?(endpoint).should be_false
  run "shards mcp start"
  pid = read_servers_json.servers_by_key["my_shard--expired"].pid
  File.exists?(endpoint).should be_true
  Process.exists?(pid).should be_true
  terminate_test_server(pid)
  sleep 200.milliseconds
  Process.exists?(pid).should be_false
  read_servers_json.servers_by_key["my_shard--expired"].pid.should eq(pid)
  File.exists?(endpoint).should be_true
  endpoint
end

describe TestMCPProcess do
  it "accepts both positive PID boundaries without terminating a process" do
    validated_server_pid(1_u32).should eq(1_u32)
    validated_server_pid(UInt32::MAX).should eq(UInt32::MAX)
  end

  it "accepts the largest Windows PID in the state file" do
    TestMCPProcess.from_json(%({"name":"test","pid":4294967295})).pid.should eq(UInt32::MAX)
  end

  it "rejects missing and out-of-range PIDs before cleanup" do
    expect_raises(JSON::SerializableError, /Missing JSON attribute: pid/) { TestMCPProcess.from_json(%({"name":"test"})) }
    expect_raises(JSON::SerializableError, /UInt32/) { TestMCPProcess.from_json(%({"name":"test","pid":4294967296})) }
    expect_raises(JSON::SerializableError, /UInt32/) { TestMCPProcess.from_json(%({"name":"test","pid":-1})) }
    expect_raises(ArgumentError, "Expected a positive server PID") { validated_server_pid(0_u32) }
  end
end

describe "Shards::MCPManager" do
  after_each do
    Dir.cd(application_path) do
      cleanup_mcp_processes
    end
  end

  describe "#status" do
    context "at the boundary of a stopped server with a stale entry" do
      it "removes the input endpoint before dropping the PID" do
        with_shard({name: "test"}) do
          endpoint = leave_stale_server
          (run "shards mcp").should contain("[stopped]")
          File.exists?(endpoint).should be_false
          read_servers_json.servers_by_key.empty?.should be_true
          (run "shards mcp").should contain("[stopped]")
        end
      end
    end

    context "just past the boundary of a removable endpoint" do
      it "reports a directory in place of the endpoint and keeps the stale entry for retry" do
        with_shard({name: "test"}) do
          endpoint = leave_stale_server
          File.delete(endpoint)
          Dir.mkdir_p(endpoint)
          File.write(File.join(endpoint, "keep"), "owned")
          ex = expect_raises(FailedCommand) { run "shards mcp --no-color" }
          (ex.stdout + ex.stderr).should contain("my_shard--expired.stdin")
          read_servers_json.servers_by_key.has_key?("my_shard--expired").should be_true
          File.read(File.join(endpoint, "keep")).should eq("owned")
          Shards::Helpers.rm_rf(endpoint)
          (run "shards mcp").should contain("[stopped]")
          read_servers_json.servers_by_key.empty?.should be_true
        end
      end
    end

    it "shows no servers when .mcp-shards.json is missing" do
      with_shard({name: "test"}) do
        output = run "shards mcp"
        output.should contain("No MCP servers configured")
      end
    end

    it "shows servers as stopped when configured but not started" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/explorer" => TestMCPCommand.new("sleep", ["60"]),
        })

        output = run "shards mcp"
        output.should contain("my_shard/explorer")
        output.should contain("[stopped]")
      end
    end
  end

  describe "#start" do
    it "starts a server and shows running status" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/sleeper" => TestMCPCommand.new("sleep", ["30"]),
        })

        (run "shards mcp").should contain("[stopped]")
        run "shards mcp start"
        output = run "shards mcp"
        output.should contain("my_shard/sleeper")
        output.should contain("[running]")
        output.should contain("PID")
      end
    end

    context "just past the boundary with no configured servers" do
      it "refuses to start and leaves no state" do
        with_shard({name: "test"}) do
          ex = expect_raises(FailedCommand) { run "shards mcp start --no-color" }
          ex.stdout.should contain("No MCP servers configured")
          File.exists?(".minecart/mcp/servers.json").should be_false
        end
      end
    end

    context "at the boundary of a single matching name" do
      it "starts a specific server by name" do
        with_shard({name: "test"}) do
          write_mcp_shards_json({
            "shard_a/server1" => TestMCPCommand.new("sleep", ["30"]),
            "shard_b/server2" => TestMCPCommand.new("sleep", ["30"]),
          })

          run "shards mcp start shard_a/server1"
          output = run "shards mcp"
          output.should contain("shard_a/server1")
          output.should contain("[running]")
          # server2 should still be stopped
          output.should match(/shard_b\/server2.*\[stopped\]/)
        end
      end
    end

    it "starts a server by partial name" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/explorer" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start explorer"
        output = run "shards mcp"
        output.should contain("my_shard/explorer")
        output.should contain("[running]")
      end
    end

    it "creates log file in .minecart/mcp/" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/logger" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start"
        state_directory = Shards.state_directory_path(application_path)
        File.exists?(File.join(state_directory, "mcp", "my_shard--logger.log")).should be_true
      end
    end

    it "creates servers.json state file" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/tracker" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start"
        state = read_servers_json
        state.version.should eq("1.0")
        state.servers_by_key["my_shard--tracker"].server_name.should eq("my_shard/tracker")
        state.servers_by_key["my_shard--tracker"].pid.should be > 0_u32
      end
    end
  end

  describe "#stop" do
    context "at the boundary of an already exited process" do
      it "cleans up its input even when stop runs before status" do
        with_shard({name: "test"}) do
          endpoint = leave_stale_server
          run "shards mcp stop"
          File.exists?(endpoint).should be_false
          read_servers_json.servers_by_key.empty?.should be_true
          (run "shards mcp stop").should contain("not running")
        end
      end
    end

    context "just past the boundary with no configuration" do
      it "refuses stop without creating state" do
        with_shard({name: "test"}) do
          ex = expect_raises(FailedCommand) { run "shards mcp stop --no-color" }
          ex.stdout.should contain("No MCP servers configured")
          File.exists?(".minecart/mcp/servers.json").should be_false
        end
      end
    end

    it "stops a running server" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/stopper" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start"
        output = run "shards mcp"
        output.should contain("[running]")

        run "shards mcp stop"
        output = run "shards mcp"
        output.should contain("[stopped]")
      end
    end

    it "handles already-stopped server gracefully" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/already" => TestMCPCommand.new("sleep", ["30"]),
        })

        # Stop without starting should not error
        output = run "shards mcp stop"
        output.should contain("not running")
      end
    end
  end

  describe "#restart" do
    context "at the boundary of a configured server with no running process" do
      it "starts the first process" do
        with_shard({name: "test"}) do
          write_mcp_shards_json({
            "my_shard/restart" => TestMCPCommand.new("sleep", ["30"]),
          })
          (run "shards mcp").should contain("[stopped]")
          run "shards mcp restart"
          (run "shards mcp").should contain("[running]")
        end
      end
    end

    context "just past the boundary with no configured servers" do
      it "refuses to restart and leaves no state" do
        with_shard({name: "test"}) do
          ex = expect_raises(FailedCommand) { run "shards mcp restart --no-color" }
          ex.stdout.should contain("No MCP servers configured")
          File.exists?(".minecart/mcp/servers.json").should be_false
        end
      end
    end

    it "keeps a real stdio reader alive across launcher exit and restart" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({"tools/compliance" => TestMCPCommand.new("minecart", ["mcp-server"])})
        (run "shards mcp").should contain("[stopped]")
        run "shards mcp start", input: Process::Redirect::Close
        first_pid = read_servers_json.servers_by_key["tools--compliance"].pid
        expect_managed_ping("first\"request")
        # The Windows relay has read to the end of its input file and is
        # polling every 50 ms; later requests must still reach this server.
        sleep 200.milliseconds
        expect_managed_ping("second-on-same-server", ["first\"request", "second-on-same-server"])
        # A request longer than the relay's 4,096-byte read arrives whole.
        long_request_id = "x" * 5_000
        ManagedPing.new(long_request_id).to_json.bytesize.should be > 4_096
        expect_managed_ping(long_request_id, ["first\"request", "second-on-same-server", long_request_id])
        read_servers_json.servers_by_key["tools--compliance"].pid.should eq(first_pid)
        Process.exists?(first_pid).should be_true
        (run "shards mcp logs compliance --no-follow").should contain("Waiting for JSON-RPC messages on stdin")
        (run "shards mcp").should contain("[running]")

        run "shards mcp restart", input: Process::Redirect::Close
        second_pid = read_servers_json.servers_by_key["tools--compliance"].pid
        second_pid.should_not eq(first_pid)
        expect_managed_ping("second")
        Process.exists?(first_pid).should be_false
        (run "shards mcp logs compliance --no-follow").should contain("Waiting for JSON-RPC messages on stdin")
        (run "shards mcp").should contain("[running]")

        run "shards mcp stop"
        Process.exists?(second_pid).should be_false
        read_servers_json.servers_by_key.empty?.should be_true
        (run "shards mcp").should contain("[stopped]")
        File.exists?(File.join(Shards.state_directory_path(application_path), "mcp", "tools--compliance.stdin")).should be_false
      end
    end

    it "restarts a server with a new PID" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/restarter" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start"
        state1 = read_servers_json
        pid1 = state1.servers_by_key["my_shard--restarter"].pid

        # Small delay to ensure new process gets different PID
        sleep 200.milliseconds

        run "shards mcp restart"
        state2 = read_servers_json
        pid2 = state2.servers_by_key["my_shard--restarter"].pid

        pid2.should_not eq(pid1)
      end
    end
  end

  describe "#logs" do
    it "shows log content with --no-follow" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/echoer" => TestMCPCommand.new("sh", ["-c", "echo 'hello from mcp server' && exec sleep 30"]),
        })

        run "shards mcp start"
        # Give the process time to write output
        sleep 500.milliseconds

        output = run "shards mcp logs echoer --no-follow"
        output.should contain("hello from mcp server")
      end
    end

    context "at the boundary of a one-line log" do
      it "reads the last line by exact name" do
        with_shard({name: "test"}) do
          write_mcp_shards_json({"my_shard/echoer" => TestMCPCommand.new("sleep", ["30"])})
          directory = File.join(Shards.state_directory_path(application_path), "mcp")
          Dir.mkdir_p(directory)
          File.write(File.join(directory, "my_shard--echoer.log"), "only line\n")
          (run "shards mcp logs my_shard/echoer --lines=1 --no-follow").should contain("only line")
        end
      end
    end

    context "just past the boundary of a configured server without a log" do
      it "reports a missing log for the resolved name" do
        with_shard({name: "test"}) do
          write_mcp_shards_json({"my_shard/echoer" => TestMCPCommand.new("sleep", ["30"])})
          ex = expect_raises(FailedCommand) { run "shards mcp logs echoer --no-follow --no-color" }
          ex.stdout.should contain("No log file found for my_shard/echoer")
        end
      end
    end

    it "errors when server name is missing" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/any" => TestMCPCommand.new("sleep", ["30"]),
        })

        ex = expect_raises(FailedCommand) { run "shards mcp logs --no-color" }
        ex.stdout.should contain("Usage")
      end
    end
  end

  describe "stale PID detection" do
    it "detects externally killed process as stopped" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/stale" => TestMCPCommand.new("sleep", ["30"]),
        })

        run "shards mcp start"
        state = read_servers_json
        pid = state.servers_by_key["my_shard--stale"].pid

        # Kill the process externally
        terminate_test_server(pid)
        sleep 200.milliseconds

        output = run "shards mcp"
        output.should contain("[stopped]")
      end
    end
  end

  describe "error handling" do
    it "errors on unknown server name" do
      with_shard({name: "test"}) do
        write_mcp_shards_json({
          "my_shard/real" => TestMCPCommand.new("sleep", ["30"]),
        })

        ex = expect_raises(FailedCommand) { run "shards mcp start nonexistent --no-color" }
        ex.stdout.should contain("Unknown MCP server")
      end
    end

    it "errors on unknown subcommand" do
      with_shard({name: "test"}) do
        ex = expect_raises(FailedCommand) { run "shards mcp invalid --no-color" }
        ex.stdout.should contain("Unknown mcp subcommand")
      end
    end
  end
end

{% if flag?(:win32) %}
  describe "Windows MCP input relay" do
    it "refuses invalid PIDs even when a real input file is available" do
      with_shard({name: "test"}) do
        ["", "0", "-1", "invalid", "4294967296", "1 2"].each do |argument|
          File.open("shard.yml", "r") do |requests|
            ex = expect_raises(FailedCommand) { run "minecart --forward-mcp-input #{argument}", input: requests }
            ex.stderr.should contain("Expected a positive server PID")
          end
        end
      end
    end

    it "accepts both valid PID edges before checking the input type" do
      ["1", "4294967295"].each do |argument|
        ex = expect_raises(FailedCommand) { run "minecart --forward-mcp-input #{argument}", input: Process::Redirect::Close }
        ex.stderr.should contain("Expected an input file")
      end
    end
  end
{% end %}
