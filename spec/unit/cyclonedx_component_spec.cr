require "./spec_helper"
require "../../src/commands/sbom"

describe Shards::Commands::SBOM::CycloneDXComponent do
  describe ".new" do
    it "uses the root manifest identity and keeps one license choice" do
      manifest = Shards::Spec.from_yaml("name: root\nversion: 1.0.0\ndescription: Project\nlicense: MIT")
      component = Shards::Commands::SBOM::CycloneDXComponent.new(manifest)
      component.bom_ref.should eq("root")
      component.description.should eq("Project")
      licenses = component.list_of_licenses || raise "Missing license choices"
      licenses.map(&.license.id).should eq(["MIT"])
    end

    context "at the boundary of a minimal manifest" do
      it "omits optional values" do
        manifest = Shards::Spec.from_yaml("name: root\nversion: 1.0.0")
        component = Shards::Commands::SBOM::CycloneDXComponent.new(manifest)
        component.list_of_licenses.should be_nil
        component.description.should be_nil
        component.list_of_authors.should be_nil
        component.list_of_references.should be_nil
        component.purl.should be_nil
      end
    end

    context "just past the boundary of a valid manifest" do
      it "rejects a missing component identity" do
        expect_raises(Shards::ParseError, "missing required attribute: name") do
          Shards::Commands::SBOM::CycloneDXComponent.new(Shards::Spec.from_yaml("version: 1.0.0"))
        end
      end
    end
  end
end
