require "./spec_helper"
require "json"

struct SPDXCreation
  include JSON::Serializable

  @[JSON::Field(key: "creators")]
  getter list_of_creators : Array(String)
  @[JSON::Field(key: "licenseListVersion")]
  getter license_list_version : String
end

struct SPDXReference
  include JSON::Serializable

  @[JSON::Field(key: "referenceType")]
  getter reference_type : String
  @[JSON::Field(key: "referenceLocator")]
  getter reference_locator : String
end

struct SPDXPackage
  include JSON::Serializable

  @[JSON::Field(key: "name")]
  getter package_name : String
  @[JSON::Field(key: "SPDXID")]
  getter spdx_id : String
  @[JSON::Field(key: "versionInfo")]
  getter version_info : String
  @[JSON::Field(key: "downloadLocation")]
  getter download_location : String
  @[JSON::Field(key: "copyrightText")]
  getter copyright_text : String
  @[JSON::Field(key: "filesAnalyzed")]
  getter? files_analyzed : Bool
  @[JSON::Field(key: "externalRefs", presence: true)]
  getter list_of_external_refs : Array(SPDXReference)?

  @[JSON::Field(ignore: true)]
  @list_of_external_refs_present : Bool = false

  def external_refs_present? : Bool
    @list_of_external_refs_present
  end
end

struct SPDXRelationship
  include JSON::Serializable

  @[JSON::Field(key: "spdxElementId")]
  getter element_id : String
  @[JSON::Field(key: "relationshipType")]
  getter relationship_type : String
  @[JSON::Field(key: "relatedSpdxElement")]
  getter related_element : String
end

struct SPDXReport
  include JSON::Serializable

  @[JSON::Field(key: "spdxVersion")]
  getter spdx_version : String
  @[JSON::Field(key: "dataLicense")]
  getter data_license : String
  @[JSON::Field(key: "SPDXID")]
  getter spdx_id : String
  @[JSON::Field(key: "name")]
  getter document_name : String
  @[JSON::Field(key: "documentNamespace")]
  getter document_namespace : String
  @[JSON::Field(key: "creationInfo")]
  getter creation_info : SPDXCreation
  @[JSON::Field(key: "packages")]
  getter list_of_packages : Array(SPDXPackage)
  @[JSON::Field(key: "relationships")]
  getter list_of_relationships : Array(SPDXRelationship)
end

struct CycloneTool
  include JSON::Serializable

  @[JSON::Field(key: "name")]
  getter tool_name : String
end

struct CycloneTools
  include JSON::Serializable

  @[JSON::Field(key: "components")]
  getter list_of_components : Array(CycloneTool)
end

struct CycloneComponent
  include JSON::Serializable

  @[JSON::Field(key: "type")]
  getter component_type : String
  @[JSON::Field(key: "name")]
  getter component_name : String
  @[JSON::Field(key: "bom-ref")]
  getter bom_ref : String
  getter version : String
  @[JSON::Field(presence: true)]
  getter purl : String?

  @[JSON::Field(ignore: true)]
  @purl_present : Bool = false

  def purl_present? : Bool
    @purl_present
  end
end

struct CycloneMetadata
  include JSON::Serializable

  getter component : CycloneComponent
  getter tools : CycloneTools
end

struct CycloneDependency
  include JSON::Serializable

  @[JSON::Field(key: "ref")]
  getter reference : String
  @[JSON::Field(key: "dependsOn")]
  getter list_of_dependencies : Array(String)
end

struct CycloneReport
  include JSON::Serializable

  @[JSON::Field(key: "bomFormat")]
  getter bom_format : String
  @[JSON::Field(key: "specVersion")]
  getter spec_version : String
  getter version : UInt8
  getter metadata : CycloneMetadata
  @[JSON::Field(key: "components")]
  getter list_of_components : Array(CycloneComponent)
  @[JSON::Field(key: "dependencies")]
  getter list_of_dependencies : Array(CycloneDependency)
end

describe "sbom" do
  it "generates SPDX 2.3 JSON by default" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      File.exists?("test.spdx.json").should be_true
      json = SPDXReport.from_json(File.read("test.spdx.json"))

      json.spdx_version.should eq("SPDX-2.3")
      json.data_license.should eq("CC0-1.0")
      json.spdx_id.should eq("SPDXRef-DOCUMENT")
      json.document_name.should eq("test-sbom")
      json.document_namespace.should start_with("https://spdx.org/spdxdocs/test-")

      # Creation info
      json.creation_info.list_of_creators.first.should start_with("Tool: minecart-")
      json.creation_info.license_list_version.should eq("3.25")

      # Packages
      packages = json.list_of_packages
      names = packages.map(&.package_name)

      # Root package + dependencies
      names.should contain("test")
      names.should contain("web")
      names.should contain("orm")
      names.should contain("pg") # transitive dep of orm

      # Root package details
      root = packages.find { |package| package.spdx_id == "SPDXRef-RootPackage" } || raise "Missing expected SBOM entry"
      root.package_name.should eq("test")
      root.files_analyzed?.should be_false
      root.copyright_text.should eq("NOASSERTION")

      # All dependency packages should have download locations
      dep_packages = packages.select { |package| package.spdx_id != "SPDXRef-RootPackage" }
      dep_packages.each do |pkg|
        pkg.download_location.should_not be_empty
        pkg.version_info.should_not be_empty
      end
    end
  end

  it "generates SPDX relationships" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      json = SPDXReport.from_json(File.read("test.spdx.json"))
      relationships = json.list_of_relationships

      # DOCUMENT DESCRIBES root
      describes = relationships.find do |relationship|
        relationship.element_id == "SPDXRef-DOCUMENT" &&
          relationship.relationship_type == "DESCRIBES"
      end
      raise "Missing DESCRIBES relationship" unless describes
      describes.related_element.should eq("SPDXRef-RootPackage")

      # Root DEPENDS_ON direct deps
      root_deps = relationships.select do |relationship|
        relationship.element_id == "SPDXRef-RootPackage" &&
          relationship.relationship_type == "DEPENDS_ON"
      end
      root_dep_names = root_deps.map(&.related_element)
      root_dep_names.should contain("SPDXRef-Package-web")
      root_dep_names.should contain("SPDXRef-Package-orm")

      # orm DEPENDS_ON pg (transitive)
      orm_deps = relationships.select do |relationship|
        relationship.element_id == "SPDXRef-Package-orm" &&
          relationship.relationship_type == "DEPENDS_ON"
      end
      orm_dep_names = orm_deps.map(&.related_element)
      orm_dep_names.should contain("SPDXRef-Package-pg")
    end
  end

  it "generates CycloneDX 1.6 JSON" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --format=cyclonedx"

      File.exists?("test.cdx.json").should be_true
      json = CycloneReport.from_json(File.read("test.cdx.json"))

      json.bom_format.should eq("CycloneDX")
      json.spec_version.should eq("1.6")
      json.version.should eq(1_u8)

      # Metadata
      json.metadata.component.component_type.should eq("application")
      json.metadata.component.component_name.should eq("test")
      json.metadata.component.bom_ref.should eq("test")
      json.metadata.tools.list_of_components.first.tool_name.should eq("shards")

      # Components
      components = json.list_of_components
      component_names = components.map(&.component_name)
      component_names.should contain("web")
      component_names.should contain("orm")
      component_names.should contain("pg")

      components.each do |comp|
        comp.component_type.should eq("library")
        comp.version.should_not be_empty
      end

      # Dependencies
      deps = json.list_of_dependencies
      root_dep = deps.find { |dependency| dependency.reference == "test" }
      root_dep.should_not be_nil
    end
  end

  it "generates CycloneDX dependency graph" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --format=cyclonedx"

      json = CycloneReport.from_json(File.read("test.cdx.json"))
      deps = json.list_of_dependencies

      # Root should depend on web and orm
      root_dep = deps.find { |dependency| dependency.reference == "test" } || raise "Missing expected SBOM entry"
      root_depends_on = root_dep.list_of_dependencies
      # Should contain refs for web and orm (could be purls or names)
      root_depends_on.size.should be >= 2
    end
  end

  it "writes to custom output path" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --output=custom-sbom.json"

      File.exists?("custom-sbom.json").should be_true
      json = SPDXReport.from_json(File.read("custom-sbom.json"))
      json.spdx_version.should eq("SPDX-2.3")
    end
  end

  it "writes CycloneDX to custom output path" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --format=cyclonedx --output=custom-cdx.json"

      File.exists?("custom-cdx.json").should be_true
      json = CycloneReport.from_json(File.read("custom-cdx.json"))
      json.bom_format.should eq("CycloneDX")
    end
  end

  it "fails without lock file" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      ex = expect_raises(FailedCommand) { run "shards sbom --no-color" }
      ex.stdout.should contain("Missing shard.lock")
    end
  end

  it "fails with unknown format" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      ex = expect_raises(FailedCommand) { run "shards sbom --format=unknown --no-color" }
      ex.stdout.should contain("Unknown SBOM format")
    end
  end

  it "handles dependencies with no transitive deps" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      json = SPDXReport.from_json(File.read("test.spdx.json"))
      packages = json.list_of_packages
      names = packages.map(&.package_name)
      names.should contain("web")
      names.size.should eq(2) # root + web
    end
  end

  it "generates valid SPDX element IDs" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      json = SPDXReport.from_json(File.read("test.spdx.json"))
      packages = json.list_of_packages
      packages.each do |pkg|
        spdx_id = pkg.spdx_id
        spdx_id.should match(/^SPDXRef-[a-zA-Z0-9.\-]+$/)
      end

      relationships = json.list_of_relationships
      relationships.each do |rel|
        rel.element_id.should match(/^SPDXRef-[a-zA-Z0-9.\-]+$/)
        rel.related_element.should match(/^SPDXRef-[a-zA-Z0-9.\-]+$/)
      end
    end
  end

  it "generates unique SPDX document namespace" do
    metadata = {
      dependencies: {web: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --output=first.json"
      run "shards sbom --output=second.json"

      first = SPDXReport.from_json(File.read("first.json"))
      second = SPDXReport.from_json(File.read("second.json"))

      first.document_namespace.should_not eq(second.document_namespace)
    end
  end

  it "includes path dependencies with NOASSERTION download" do
    metadata = {
      dependencies: {foo: {path: rel_path(:foo)}},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      json = SPDXReport.from_json(File.read("test.spdx.json"))
      packages = json.list_of_packages
      foo_pkg = packages.find { |package| package.package_name == "foo" }
      raise "Missing foo package" unless foo_pkg
      foo_pkg.download_location.should eq("NOASSERTION")
    end
  end

  it "path dependencies have no purl in SPDX" do
    metadata = {
      dependencies: {foo: {path: rel_path(:foo)}},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      json = SPDXReport.from_json(File.read("test.spdx.json"))
      packages = json.list_of_packages
      foo_pkg = packages.find { |package| package.package_name == "foo" } || raise "Missing expected SBOM entry"
      foo_pkg.list_of_external_refs.should be_nil
      foo_pkg.external_refs_present?.should be_false
    end
  end

  it "path dependencies have no purl in CycloneDX" do
    metadata = {
      dependencies: {foo: {path: rel_path(:foo)}},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --format=cyclonedx"

      json = CycloneReport.from_json(File.read("test.cdx.json"))
      components = json.list_of_components
      foo_comp = components.find { |component| component.component_name == "foo" } || raise "Missing expected SBOM entry"
      foo_comp.purl.should be_nil
      foo_comp.purl_present?.should be_false
    end
  end

  it "SPDX output has valid JSON structure" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom"

      content = File.read("test.spdx.json")
      # Parsing requires every schema field below.
      json = SPDXReport.from_json(content)

      # Required SPDX fields
      json.spdx_version.should_not be_nil
      json.data_license.should_not be_nil
      json.spdx_id.should_not be_nil
      json.document_name.should_not be_nil
      json.document_namespace.should_not be_nil
      json.creation_info.should_not be_nil
      json.list_of_packages.should_not be_nil
      json.list_of_relationships.should_not be_nil
    end
  end

  it "CycloneDX output has valid JSON structure" do
    metadata = {
      dependencies: {web: "*", orm: "*"},
    }
    with_shard(metadata) do
      run "shards install"
      run "shards sbom --format=cyclonedx"

      content = File.read("test.cdx.json")
      json = CycloneReport.from_json(content)

      # Required CycloneDX fields
      json.bom_format.should_not be_nil
      json.spec_version.should_not be_nil
      json.version.should_not be_nil
      json.metadata.should_not be_nil
      json.list_of_components.should_not be_nil
      json.list_of_dependencies.should_not be_nil
    end
  end
end
