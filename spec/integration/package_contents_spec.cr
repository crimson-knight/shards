require "./spec_helper"
require "json"

class Shards::Specs::PackageIntegrityReport
  include JSON::Serializable

  getter report : Report

  class Report
    include JSON::Serializable
    getter sections : Sections
  end

  class Sections
    include JSON::Serializable
    getter integrity : Integrity
  end

  class Integrity
    include JSON::Serializable
    getter? all_verified : Bool
    @[JSON::Field(key: "dependencies")]
    getter list_of_dependencies : Array(Entry)
  end

  class Entry
    include JSON::Serializable
    @[JSON::Field(key: "name")]
    getter package_name : String
    getter? verified : Bool
    getter reason : String
  end
end

private def package_integrity : Shards::Specs::PackageIntegrityReport::Integrity
  run "minecart compliance-report --sections=integrity --no-color"
  Shards::Specs::PackageIntegrityReport.from_json(File.read("test-compliance-report.json")).report.sections.integrity
end

describe "Git package contents", tags: %w[git] do
  it "updates the installed subset while pinning the whole source and keeping selected references" do
    create_git_repository "projected_docs"
    create_file "projected_docs", ".minecart-exclude", "docs\nspec\n"
    create_file "projected_docs", "docs/guide.md", "development"
    create_file "projected_docs", "references/available.md", "runtime"
    create_file "projected_docs", "spec/fixture", "fixture"
    create_git_release "projected_docs", "1.0.0", {ai_docs: {include: ["docs/guide.md", "references/available.md"]}}
    full = fixture_source_sha256(git_path("projected_docs"), "v1.0.0")

    with_shard({dependencies: {projected_docs: "1.0.0"}}) do
      run "minecart update --no-color"
      lock = File.read("shard.lock")
      lock.should contain("checksum: #{full}")
      reference = File.join(".claude", "skills", "projected_docs--docs", "reference")
      File.read(File.join(reference, "available.md")).should eq("runtime")
      File.exists?(File.join(reference, "guide.md")).should be_false
      File.exists?(install_path("projected_docs", "docs")).should be_false
      File.exists?(install_path("projected_docs", "spec")).should be_false
      run "minecart install --frozen --no-color"
      File.read("shard.lock").should eq(lock)
      intact = package_integrity
      intact.all_verified?.should be_true
      intact.list_of_dependencies.size.should eq(1)
      intact.list_of_dependencies.first.package_name.should eq("projected_docs")
      intact.list_of_dependencies.first.reason.should eq("checksum match")
      File.write(install_path("projected_docs", "extra"), "unexpected")
      changed = package_integrity
      changed.all_verified?.should be_false
      changed.list_of_dependencies.first.verified?.should be_false
      changed.list_of_dependencies.first.reason.should eq("checksum mismatch")
      File.read("shard.lock").should eq(lock)
    end
  end

  it "reinstalls a complete verified copy before running a script that needs a declared folder" do
    create_git_repository "projected_script"
    create_file "projected_script", ".minecart-exclude", "spec"
    create_file "projected_script", "spec/input", "trusted"
    create_file "projected_script", "Makefile", "all:\n\tcp spec/input result\n"
    {% if flag?(:win32) %}
      create_executable "projected_script", "make", %(File.copy("spec/input", "result"))
    {% end %}
    create_git_release "projected_script", "1.0.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {projected_script: "1.0.0"}}) do
      run "minecart install --skip-postinstall --no-color"
      original = File.read("shard.lock")
      input = install_path("projected_script", "spec/input")
      output = install_path("projected_script", "result")
      File.read(input).should eq("trusted")
      File.exists?(output).should be_false
      File.write(input, "edited")
      run "minecart run-script projected_script --no-color"
      File.read(input).should eq("trusted")
      File.read(output).should eq("trusted")
      File.read("shard.lock").should eq(original)
    end
  end
end
