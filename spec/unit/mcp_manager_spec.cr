require "./spec_helper"
require "../../src/mcp_manager"

describe Shards::MCPManager::ServerStatusInfo do
  it "reports both server states through the predicate and original reader" do
    stopped = Shards::MCPManager::ServerStatusInfo.new("example", false, nil, "stdio", nil)
    stopped.running?.should be_false
    stopped.running.should be_false
    started = Shards::MCPManager::ServerStatusInfo.new("example", true, 1_i64, "stdio", nil)
    started.running?.should be_true
    started.running.should be_true
  end
end
