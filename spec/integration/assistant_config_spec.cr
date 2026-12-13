require "./spec_helper"
require "../../src/assistant_config"

module AssistantConfigSpecSupport
  def self.install_version(project : String, version : String)
    files = Shards::AssistantVersions::VERSIONS[version]
    info = Shards::AssistantConfigInfo.new(File.join(project, ".claude", Shards::ASSISTANT_CONFIG_FILENAME))
    info.installed_version = version
    info.installed_at = Time.utc.to_rfc3339
    info.components = {"mcp" => true, "skills" => true, "agents" => true, "settings" => true}

    files.each do |relative_path, content|
      next if relative_path == Shards::AssistantVersions::REMOVED_FILES_KEY

      full_path = File.join(project, relative_path)
      Dir.mkdir_p(File.dirname(full_path))
      File.write(full_path, content)
      info.files[relative_path] = Shards::AIDocsInfo.checksum(content)
    end

    info.save
  end
end

module Shards
  describe AssistantConfig do
    describe ".update" do
      it "upgrades backslash tracker keys once without removing current or edited files" do
        project = File.tempname("assistant_windows", "test")
        Dir.mkdir_p(project)
        AssistantConfig.install(project)
        tracker = File.join(project, ".claude", ASSISTANT_CONFIG_FILENAME)
        info = AssistantConfigInfo.new(tracker)
        info.files = info.files.transform_keys(&.tr("/", "\\"))
        current = File.join(project, ".claude", "CLAUDE.md")
        original = File.read(current)
        edited = File.join(project, ".claude", "settings.json")
        File.write(edited, "local settings")
        obsolete = File.join(project, ".claude", "old.md")
        File.write(obsolete, "old")
        info.files[".\\.claude\\old.md"] = AIDocsInfo.checksum("old")
        info.save
        info.files.has_key?(".\\.claude\\CLAUDE.md").should be_true
        File.exists?(obsolete).should be_true

        Dir.cd(project) { run "minecart assistant update" }.should contain("Removed 1 obsolete file")
        File.read(current).should eq(original)
        File.read(edited).should eq("local settings")
        File.exists?(obsolete).should be_false
        AssistantConfigInfo.new(tracker).files.has_key?("./.claude/CLAUDE.md").should be_true
        saved = File.read(tracker)
        Dir.cd(project) { run "minecart assistant update" }.should contain("up to date")
        File.read(tracker).should eq(saved)
        File.read(current).should eq(original)
        File.read(edited).should eq("local settings")
      ensure
        Shards::Helpers.rm_rf(project) if project
      end

      context "at the boundary of an empty obsolete directory" do
        it "migrates pristine 2025.11.25.2 files from shards-cli to minecart-cli" do
          project = File.tempname("assistant_upgrade_pristine", "test")
          Dir.mkdir_p(project)
          AssistantConfigSpecSupport.install_version(project, "2025.11.25.2")

          output = Dir.cd(project) { run "minecart assistant update" }

          output.should contain("Updated")
          output.should contain("Removed 4 obsolete file(s).")
          File.exists?(File.join(project, ".claude/skills/shards-cli")).should be_false
          File.exists?(File.join(project, ".claude/skills/minecart-cli/SKILL.md")).should be_true
          File.exists?(File.join(project, ".claude/skills/minecart-cli/reference/commands.md")).should be_true
          File.exists?(File.join(project, ".claude/skills/minecart-cli/reference/shard-yml-format.md")).should be_true
          File.exists?(File.join(project, ".claude/skills/minecart-cli/reference/ai-docs-guide.md")).should be_true

          info = AssistantConfigInfo.new(File.join(project, ".claude", ASSISTANT_CONFIG_FILENAME))
          info.installed_version.should eq("2025.11.25.3")
          info.files.keys.any?(&.includes?("/skills/shards-cli/")).should be_false
          info.files.keys.any?(&.includes?("/skills/minecart-cli/")).should be_true
        ensure
          Shards::Helpers.rm_rf(project) if project
        end
      end

      context "just past the boundary with one local edit" do
        it "keeps a user-edited obsolete file and warns during migration" do
          project = File.tempname("assistant_upgrade_modified", "test")
          Dir.mkdir_p(project)
          AssistantConfigSpecSupport.install_version(project, "2025.11.25.2")
          edited_path = File.join(project, ".claude/skills/shards-cli/SKILL.md")
          File.write(edited_path, "User-owned assistant instructions\n")

          output = Dir.cd(project) { run "minecart assistant update" }

          output.should contain("Keeping locally modified obsolete assistant file")
          output.should contain(".claude/skills/shards-cli/SKILL.md")
          File.read(edited_path).should eq("User-owned assistant instructions\n")
          File.exists?(File.join(project, ".claude/skills/shards-cli/reference")).should be_false
          File.exists?(File.join(project, ".claude/skills/minecart-cli/SKILL.md")).should be_true

          info = AssistantConfigInfo.new(File.join(project, ".claude", ASSISTANT_CONFIG_FILENAME))
          info.installed_version.should eq("2025.11.25.3")
          info.files.has_key?("./.claude/skills/shards-cli/SKILL.md").should be_false
        ensure
          Shards::Helpers.rm_rf(project) if project
        end
      end

      context "just past the boundary with a missing tracker" do
        it "refuses an update and leaves the project untouched" do
          with_shard({name: "test"}) do
            output = run "minecart assistant update --no-color"
            output.should contain("No assistant config installed")
            File.exists?(".claude").should be_false
          end
        end
      end
    end

    it "installs only Minecart CLI skill paths on a fresh init" do
      project = File.tempname("assistant_init_minecart", "test")
      Dir.mkdir_p(project)

      output = Dir.cd(project) { run "minecart assistant init" }

      output.should contain(".claude/skills/minecart-cli/SKILL.md")
      File.exists?(File.join(project, ".claude/skills/minecart-cli/SKILL.md")).should be_true
      File.exists?(File.join(project, ".claude/skills/shards-cli")).should be_false

      info = AssistantConfigInfo.new(File.join(project, ".claude", ASSISTANT_CONFIG_FILENAME))
      info.installed_version.should eq("2025.11.25.3")
    ensure
      Shards::Helpers.rm_rf(project) if project
    end
  end
end
