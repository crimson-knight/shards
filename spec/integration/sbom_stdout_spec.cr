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

private def capture_streamed_sbom(format : String) : String
  document = IO::Memory.new
  diagnostics = IO::Memory.new
  status = Process.run("minecart", ["sbom", "--format=#{format}", "--output=/dev/stdout", "--no-color"],
    output: document, error: diagnostics)
  status.success?.should be_true
  diagnostics.to_s.should contain("Fetching")
  document.to_s
end

describe "SBOM from a lock without installed dependencies" do
  it "separates fetch diagnostics from either complete document" do
    with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}) do
      File.exists?(install_path("web")).should be_false
      StreamedSPDX.from_json(capture_streamed_sbom("spdx")).spdx_version.should eq("SPDX-2.3")
      StreamedCycloneDX.from_json(capture_streamed_sbom("cyclonedx")).bom_format.should eq("CycloneDX")
    end
  end

  it "returns structured content when the compliance server resolves a locked dependency" do
    with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}) do
      File.exists?(install_path("web")).should be_false
      request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"sbom","arguments":{}}})
      output = run "minecart mcp-server", input: IO::Memory.new(request + "\n")
      response = output.lines.find(&.starts_with?("{")) || raise "Missing SBOM response"
      StructuredSBOMResponse.from_json(response).result.structured_content.spdx_version.should eq("SPDX-2.3")
    end
  end
end

struct CycloneDXDocument
  include JSON::Serializable

  struct Metadata
    include JSON::Serializable
    getter component : Component
  end

  struct License
    include JSON::Serializable
    getter id : String
  end

  struct LicenseChoice
    include JSON::Serializable
    getter license : License
  end

  struct Component
    include JSON::Serializable
    getter description : String?
    @[JSON::Field(key: "licenses")]
    getter list_of_licenses : Array(LicenseChoice) = [] of LicenseChoice
  end

  getter metadata : Metadata
  @[JSON::Field(key: "components")]
  getter list_of_components : Array(Component)
end

describe "CycloneDX component details" do
  it "writes root and library licenses in separate nested choices and omits absent fields" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      dependency = install_path("web", "shard.yml")
      File.open("shard.yml", "a") { |file| file.puts "description: Project\nlicense: MIT" }
      File.open(dependency, "a") { |file| file.puts "description: Library\nlicense: Apache-2.0" }
      output = run "shards sbom --format=cyclonedx --output=/dev/stdout"
      report = CycloneDXDocument.from_json(output)
      project = report.metadata.component
      project.description.should eq("Project")
      project.list_of_licenses.map(&.license.id).should eq(["MIT"])
      library = report.list_of_components.first
      library.description.should eq("Library")
      library.list_of_licenses.map(&.license.id).should eq(["Apache-2.0"])
    end
  end

  it "omits blank or missing descriptions and licenses on both component types" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      File.open("shard.yml", "a") { |file| file.puts "description: ''\nlicense: ''" }
      output = run "shards sbom --format=cyclonedx --output=/dev/stdout"
      output.should_not contain(%("licenses":))
      output.should_not contain(%("description":))
    end
  end
end
