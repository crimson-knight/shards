require "./spec_helper"
require "../../src/mcp_manager"

describe Shards::MCPManager::ServerStatusInfo do
  it "reports both server states through the predicate and original reader" do
    stopped = Shards::MCPManager::ServerStatusInfo.new("example", false, nil, "stdio", nil)
    stopped.running?.should be_false
    stopped.running.should be_false
    started = Shards::MCPManager::ServerStatusInfo.new("example", true, 1_u32.to_i64, "stdio", nil)
    started.running?.should be_true
    started.running.should be_true
  end
end

{% if flag?(:win32) %}
  class Shards::MCPManager
    # Lets the spec inspect the original handle at the exact spawn boundary.
    def probe_spawn(stream : IO::FileDescriptor, & : -> Process) : Process
      with_private_pipe(stream) { yield }
    end
  end

  private def handle_flags(stream : IO::FileDescriptor) : UInt32
    if LibC.GetHandleInformation(LibC::HANDLE.new(stream.fd), out flags) == 0
      raise IO::Error.from_winerror("GetHandleInformation")
    end
    flags
  end

  describe "Windows MCP launch handles" do
    it "restores the same pipe's flags after success and an exception" do
      manager = Shards::MCPManager.new(tmp_path)
      IO.pipe(read_blocking: true, write_blocking: true) do |_reader, writer|
        original = writer.fd
        [0_u32, 1_u32].each do |inherit|
          LibC.SetHandleInformation(LibC::HANDLE.new(original), 1_u32, inherit).should_not eq(0)
          before = handle_flags(writer)
          (before & 1_u32).should eq(inherit)
          child = manager.probe_spawn(writer) do
            writer.fd.should eq(original)
            (handle_flags(writer) & 1_u32).should eq(0_u32)
            Process.new("cmd.exe", ["/c", "exit", "0"])
          end
          child.wait.success?.should be_true
          writer.fd.should eq(original)
          handle_flags(writer).should eq(before)
          expect_raises(IO::Error, /missing-mcp-fixture/) do
            manager.probe_spawn(writer) do
              (handle_flags(writer) & 1_u32).should eq(0_u32)
              Process.new("missing-mcp-fixture.exe")
            end
          end
          writer.fd.should eq(original)
          handle_flags(writer).should eq(before)
        end
      end
    end

    it "leaves a regular file unchanged during process creation" do
      File.open(File.join(tmp_path, "capture.log"), "w") do |file|
        LibC.SetHandleInformation(LibC::HANDLE.new(file.fd), 1_u32, 1_u32).should_not eq(0)
        before = handle_flags(file)
        child = Shards::MCPManager.new(tmp_path).probe_spawn(file) do
          handle_flags(file).should eq(before)
          Process.new("cmd.exe", ["/c", "exit", "0"])
        end
        child.wait.success?.should be_true
        handle_flags(file).should eq(before)
      end
    end
  end
{% end %}
