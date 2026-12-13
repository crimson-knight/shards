require "./spec_helper"
require "json"

struct StreamedSPDX
  include JSON::Serializable

  @[JSON::Field(key: "spdxVersion")]
  getter spdx_version : String
end

struct StreamedCycloneDX
  include JSON::Serializable

  @[JSON::Field(key: "bomFormat")]
  getter bom_format : String
end

describe "SBOM standard output" do
  it "returns a single decodable document in either supported format" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      spdx = run "shards sbom --format=spdx --output=/dev/stdout"
      StreamedSPDX.from_json(spdx).spdx_version.should eq("SPDX-2.3")
      cyclonedx = run "shards sbom --format=cyclonedx --output=/dev/stdout"
      StreamedCycloneDX.from_json(cyclonedx).bom_format.should eq("CycloneDX")
    end
  end
end

struct StructuredSBOMResponse
  include JSON::Serializable

  struct Result
    include JSON::Serializable

    @[JSON::Field(key: "structuredContent")]
    getter structured_content : StreamedSPDX
  end

  getter result : Result
end

describe "compliance server SBOM response" do
  it "publishes the streamed document as structured content" do
    with_shard({dependencies: {web: "*"}}) do
      run "minecart install --no-color"
      request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"sbom","arguments":{}}})
      output = run "minecart mcp-server", input: IO::Memory.new(request + "\n")
      response = output.lines.find(&.starts_with?("{")) || raise "Missing SBOM response"
      StructuredSBOMResponse.from_json(response).result.structured_content.spdx_version.should eq("SPDX-2.3")
    end
  end
end
