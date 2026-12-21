require "./spec_helper"
require "json"
require "../../src/package"
require "../../src/ai_docs"
require "../../src/ai_docs_info"
require "../../src/clone_or_copy_file"

private SKILL_PATH   = ".claude/skills/docs_shard--probe/SKILL.md"
private SOURCE_SKILL = ".claude/skills/probe/SKILL.md"
private CHECKSUM     = "sha256-v2:#{"a" * 64}"

private def project_path : String
  File.join(tmp_path, "ai_docs_project")
end

private def tracker : Shards::AIDocsInfo
  Shards::AIDocsInfo.new(File.join(project_path, ".claude", Shards::AI_DOCS_INFO_FILENAME))
end

private def docs_package(version : String = "1.0.0", checksum : String? = CHECKSUM) : Shards::Package
  resolver = Shards::GitResolver.new("docs_shard", git_url(:docs_shard))
  package = Shards::Package.new("docs_shard", resolver, Shards::Version.new(version), checksum: checksum)
  package.install
  package
end

# Installs the package's docs with a tracker read from disk, the way each
# `minecart install` starts with the tracker the last one saved.
private def install_docs(package : Shards::Package) : Shards::AIDocsInfo
  saved_tracker = tracker
  Shards::AIDocsInstaller.new(project_path).install([package], saved_tracker)
  tracker
end

private def destination : String
  File.join(project_path, SKILL_PATH)
end

# Changes the installed shard's copy of the skill. The package version and
# checksum stay as they are, so only an install that reads the source sees it.
private def change_installed_source(content : String) : Nil
  File.write(File.join(Shards.install_path, "docs_shard", SOURCE_SKILL), content)
end

module Shards
  describe AIDocsInstaller do
    before_each do
      create_git_repository "docs_shard"
      create_file "docs_shard", SOURCE_SKILL, "upstream skill"
      create_git_release "docs_shard", "1.0.0"
      create_file "docs_shard", SOURCE_SKILL, "upstream skill 2"
      create_git_release "docs_shard", "2.0.0"
      Dir.mkdir_p(project_path)
    end

    describe "#install" do
      it "records the source checksum and each file's stats on the first install" do
        saved_tracker = install_docs(docs_package)

        File.read(destination).should eq("upstream skill")
        entry = saved_tracker.shards["docs_shard"]
        entry.version.should eq("1.0.0")
        entry.source_checksum.should eq(CHECKSUM)
        entry.files[SKILL_PATH].destination_stat.should eq(AIDocsInfo::DestinationStat.of(destination))
      end

      it "reads no source file when the version, checksum and every installed file are unchanged" do
        package = docs_package
        recorded = install_docs(package).shards["docs_shard"].files[SKILL_PATH]

        change_installed_source("changed without a new version")
        saved_tracker = install_docs(package)

        File.read(destination).should eq("upstream skill")
        saved_tracker.shards["docs_shard"].files[SKILL_PATH].upstream_checksum.should eq(recorded.upstream_checksum)
        saved_tracker.shards["docs_shard"].files[SKILL_PATH].destination_stat.should eq(recorded.destination_stat)
      end

      it "compares in full when an installed file's modification time changed" do
        package = docs_package
        install_docs(package)
        change_installed_source("changed without a new version")

        File.touch(destination, Time.unix(1_700_000_000))
        saved_tracker = install_docs(package)

        File.read(destination).should eq("changed without a new version")
        saved_tracker.shards["docs_shard"].files[SKILL_PATH].destination_stat.should eq(AIDocsInfo::DestinationStat.of(destination))
      end

      it "keeps a user's edit and saves the upstream copy when the size changed" do
        package = docs_package
        install_docs(package)
        change_installed_source("changed without a new version")

        File.write(destination, "user edit")
        install_docs(package)

        File.read(destination).should eq("user edit")
        File.read("#{destination}.upstream").should eq("changed without a new version")
      end

      it "compares in full on every install while a file is modified by the user" do
        package = docs_package
        install_docs(package)
        File.write(destination, "user edit")
        install_docs(package).shards["docs_shard"].files[SKILL_PATH].user_modified?.should be_true

        change_installed_source("second upstream change")
        install_docs(package)

        File.read("#{destination}.upstream").should eq("second upstream change")
      end

      it "writes a deleted file again" do
        package = docs_package
        install_docs(package)

        File.delete(destination)
        install_docs(package)

        File.read(destination).should eq("upstream skill")
      end

      it "compares in full when the version changed" do
        install_docs(docs_package("1.0.0"))

        saved_tracker = install_docs(docs_package("2.0.0"))

        File.read(destination).should eq("upstream skill 2")
        saved_tracker.shards["docs_shard"].version.should eq("2.0.0")
      end

      it "compares in full when the source checksum changed" do
        install_docs(docs_package)
        # Installing the package again writes a fresh copy, so the source is
        # changed after it.
        package_under_new_checksum = docs_package(checksum: "sha256-v2:#{"b" * 64}")
        change_installed_source("changed under a new checksum")

        saved_tracker = install_docs(package_under_new_checksum)

        File.read(destination).should eq("changed under a new checksum")
        saved_tracker.shards["docs_shard"].source_checksum.should eq("sha256-v2:#{"b" * 64}")
      end

      it "compares in full when the source checksum is unknown" do
        package = docs_package(checksum: nil)
        install_docs(package).shards["docs_shard"].source_checksum.should be_nil
        change_installed_source("changed without a checksum")

        install_docs(package)

        File.read(destination).should eq("changed without a checksum")
      end

      it "compares in full once for a tracker without stats, then records them" do
        package = docs_package
        install_docs(package)
        saved_tracker = tracker
        file_entry = saved_tracker.shards["docs_shard"].files[SKILL_PATH]
        file_entry.destination_stat = nil
        saved_tracker.save
        change_installed_source("changed before stats were recorded")

        saved_tracker = install_docs(package)

        File.read(destination).should eq("changed before stats were recorded")
        saved_tracker.shards["docs_shard"].files[SKILL_PATH].destination_stat.should_not be_nil
      end

      it "compares in full on every install for a shard with a postinstall script" do
        create_git_repository "docs_script"
        create_file "docs_script", SOURCE_SKILL, "scripted skill"
        create_git_release "docs_script", "1.0.0", {scripts: {postinstall: "true"}}
        package = Package.new("docs_script", GitResolver.new("docs_script", git_url(:docs_script)), Version.new("1.0.0"), checksum: CHECKSUM)
        package.install
        install_docs(package)

        File.write(File.join(Shards.install_path, "docs_script", SOURCE_SKILL), "written by the script")
        install_docs(package)

        File.read(File.join(project_path, ".claude/skills/docs_script--probe/SKILL.md")).should eq("written by the script")
      end

      {% unless flag?(:win32) %}
        it "writes a linked source file from the bytes it points to" do
          create_git_repository "docs_link"
          create_file "docs_link", "docs/real.md", "linked skill"
          Dir.mkdir_p(File.join(git_path(:docs_link), ".claude/skills/probe"))
          File.symlink("../../../docs/real.md", File.join(git_path(:docs_link), ".claude/skills/probe/SKILL.md"))
          create_git_release "docs_link", "1.0.0"
          package = Package.new("docs_link", GitResolver.new("docs_link", git_url(:docs_link)), Version.new("1.0.0"), checksum: CHECKSUM)
          package.install

          install_docs(package)

          linked_destination = File.join(project_path, ".claude/skills/docs_link--probe/SKILL.md")
          File.symlink?(linked_destination).should be_false
          File.read(linked_destination).should eq("linked skill")
        end

        it "writes through a destination link, keeps it, and sees an edit through it" do
          package = docs_package
          install_docs(package)
          link_target = File.join(tmp_path, "linked_target.md")
          File.write(link_target, "upstream skill")
          # Linux file times can repeat within one clock tick; an older time
          # makes the swap to a link visible in the stats on every system.
          File.touch(link_target, Time.unix(1_600_000_000))
          File.delete(destination)
          File.symlink(link_target, destination)
          change_installed_source("changed under a link")

          install_docs(package)

          File.symlink?(destination).should be_true
          File.read(link_target).should eq("changed under a link")

          File.write(link_target, "edited through the link")
          File.touch(link_target, Time.unix(1_600_000_100))
          change_installed_source("changed again")
          install_docs(package)

          File.read(link_target).should eq("edited through the link")
          File.read("#{destination}.upstream").should eq("changed again")
        end
      {% end %}

      it "compares a path dependency in full on every install" do
        create_path_repository "docs_path", "1.0.0"
        create_file "docs_path", SOURCE_SKILL, "path skill"
        package = Package.new("docs_path", PathResolver.new("docs_path", git_path("docs_path")), Version.new("1.0.0"), checksum: CHECKSUM)
        package.install
        install_docs(package)

        create_file "docs_path", SOURCE_SKILL, "edited path skill"
        install_docs(package)

        File.read(File.join(project_path, ".claude/skills/docs_path--probe/SKILL.md")).should eq("edited path skill")
      end
    end
  end

  describe AIDocsInstaller do
    describe "#install and #prune" do
      it "installs each kind of doc a shard ships and prunes all of them" do
        create_git_repository "kit"
        create_file "kit", ".claude/skills/probe/SKILL.md", "kit skill"
        create_file "kit", ".claude/agents/reviewer.md", "kit agent"
        create_file "kit", ".claude/agents/notes.txt", "not an agent"
        create_file "kit", ".claude/commands/check.md", "kit command"
        create_file "kit", ".claude/commands/skipped.md", "excluded command"
        create_file "kit", ".claude/settings.json", "{}"
        create_file "kit", "CLAUDE.md", "kit context"
        create_file "kit", "AGENTS.md", "kit agents"
        create_file "kit", "docs/extra.md", "kit extra"
        create_file "kit", ".mcp.json", %({"mcpServers": {"srv": {"command": "./bin/srv", "args": ["./data", "--flag"]}}})
        create_git_release "kit", "1.0.0", {ai_docs: {include: ["docs/extra.md", "docs/missing.md"], exclude: [".claude/commands/skipped.md"]}}
        create_git_repository "plain"
        create_file "plain", "CLAUDE.md", "plain context"
        create_git_release "plain", "1.0.0"
        create_git_repository "bare", "1.0.0"
        Dir.mkdir_p(project_path)

        list_of_packages = ["kit", "plain", "bare"].map do |name|
          package = Package.new(name, GitResolver.new(name, git_url(name)), Version.new("1.0.0"), checksum: CHECKSUM)
          package.install
          package
        end
        installer = AIDocsInstaller.new(project_path)
        installer.has_ai_docs?(list_of_packages[2]).should be_false
        installer.install(list_of_packages, tracker)

        claude = File.join(project_path, ".claude")
        File.read(File.join(claude, "skills/kit--probe/SKILL.md")).should eq("kit skill")
        File.read(File.join(claude, "agents/kit--reviewer.md")).should eq("kit agent")
        File.exists?(File.join(claude, "agents/kit--notes.txt")).should be_false
        File.read(File.join(claude, "commands/kit:check.md")).should eq("kit command")
        File.exists?(File.join(claude, "commands/kit:skipped.md")).should be_false
        File.exists?(File.join(claude, "settings.json")).should be_false
        File.read(File.join(claude, "skills/kit--docs/reference/CLAUDE.md")).should eq("kit context")
        File.read(File.join(claude, "skills/kit--docs/reference/AGENTS.md")).should eq("kit agents")
        File.read(File.join(claude, "skills/kit--docs/reference/extra.md")).should eq("kit extra")
        File.read(File.join(claude, "skills/plain--docs/SKILL.md")).should contain("name: plain--docs\n")
        File.read(File.join(claude, "skills/plain--docs/SKILL.md")).should end_with("plain context")
        mcp_servers = JSON.parse(File.read(File.join(project_path, ".mcp-shards.json")))["mcpServers"]
        # Paths use the platform separator, as Path#normalize writes them.
        mcp_servers["kit/srv"]["command"].should eq(Path["lib", "kit", "bin", "srv"].normalize.to_s)
        mcp_servers["kit/srv"]["args"].as_a.map(&.as_s).should eq([Path["lib", "kit", "data"].normalize.to_s, "--flag"])
        tracker.shards.keys.sort!.should eq(["kit", "plain"])

        File.write(File.join(claude, "skills/kit--probe/SKILL.md.upstream"), "old upstream")
        installer.prune(["kit"], tracker)

        Dir.exists?(File.join(claude, "skills/kit--probe")).should be_false
        Dir.exists?(File.join(claude, "skills/kit--docs")).should be_false
        File.exists?(File.join(claude, "agents/kit--reviewer.md")).should be_false
        {% unless flag?(:win32) %}
          # On NTFS a colon names a data stream of the file "kit", which the
          # prune's directory listing does not show (#53).
          File.exists?(File.join(claude, "commands/kit:check.md")).should be_false
        {% end %}
        File.exists?(File.join(project_path, ".mcp-shards.json")).should be_false
        File.exists?(File.join(claude, "skills/plain--docs/SKILL.md")).should be_true
        tracker.shards.keys.should eq(["plain"])
        installer.prune([] of String, tracker)
      end
    end
  end

  describe AIDocsInfo do
    describe "#load" do
      it "round-trips the source checksum and the largest stats a file can have" do
        path = File.join(project_path, ".claude", AI_DOCS_INFO_FILENAME)
        saved_tracker = AIDocsInfo.new(path)
        stat = AIDocsInfo::DestinationStat.new(UInt64::MAX, Int64::MIN, 999_999_999_u32)
        saved_tracker.shards["docs_shard"] = AIDocsInfo::ShardEntry.new("1.0.0", {SKILL_PATH => AIDocsInfo::FileEntry.new("sha256:x", "sha256:x", stat)}, CHECKSUM)
        saved_tracker.save

        loaded = AIDocsInfo.new(path)
        loaded.shards["docs_shard"].source_checksum.should eq(CHECKSUM)
        loaded.shards["docs_shard"].files[SKILL_PATH].destination_stat.should eq(stat)
      end

      it "records no stats for a field one step outside its type or a missing field" do
        path = File.join(project_path, ".claude", AI_DOCS_INFO_FILENAME)
        Dir.mkdir_p(File.dirname(path))
        File.write(path, <<-YAML)
          version: "1.0"
          shards:
            docs_shard:
              version: 1.0.0
              files:
                past_nanosecond:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                  modified_at_unix_seconds: 1
                  modified_at_nanosecond: 1000000000
                negative_size:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: -1
                  modified_at_unix_seconds: 1
                  modified_at_nanosecond: 0
                missing_time:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                smallest:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 0
                  modified_at_unix_seconds: 0
                  modified_at_nanosecond: 0
                largest_seconds:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                  modified_at_unix_seconds: 9223372036854775807
                  modified_at_nanosecond: 0
                size_past_largest:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 18446744073709551616
                  modified_at_unix_seconds: 1
                  modified_at_nanosecond: 0
                seconds_past_largest:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                  modified_at_unix_seconds: 9223372036854775808
                  modified_at_nanosecond: 0
                seconds_past_smallest:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                  modified_at_unix_seconds: -9223372036854775809
                  modified_at_nanosecond: 0
                negative_nanosecond:
                  upstream_checksum: sha256:x
                  installed_checksum: sha256:x
                  size: 1
                  modified_at_unix_seconds: 1
                  modified_at_nanosecond: -1
          YAML

        files = AIDocsInfo.new(path).shards["docs_shard"].files
        files["past_nanosecond"].destination_stat.should be_nil
        files["negative_size"].destination_stat.should be_nil
        files["missing_time"].destination_stat.should be_nil
        files["largest_seconds"].destination_stat.should eq(AIDocsInfo::DestinationStat.new(1_u64, Int64::MAX, 0_u32))
        files["size_past_largest"].destination_stat.should be_nil
        files["seconds_past_largest"].destination_stat.should be_nil
        files["seconds_past_smallest"].destination_stat.should be_nil
        files["negative_nanosecond"].destination_stat.should be_nil
        files["smallest"].destination_stat.should eq(AIDocsInfo::DestinationStat.new(0_u64, 0_i64, 0_u32))
        AIDocsInfo.new(path).shards["docs_shard"].source_checksum.should be_nil
      end
    end
  end

  describe Helpers do
    describe ".clone_or_copy_file" do
      it "writes the same bytes and mode, replacing a file already there" do
        source = File.join(tmp_path, "clone_source.md")
        target = File.join(tmp_path, "clone_target.md")
        File.write(source, "cloned bytes")
        File.chmod(source, 0o755)
        File.write(target, "old bytes that are longer")

        cloned = Helpers.clone_or_copy_file(source, target)

        File.read(target).should eq("cloned bytes")
        File.info(target).permissions.should eq(File.info(source).permissions)
        {% if flag?(:darwin) %}
          cloned.should be_true
        {% else %}
          cloned.should be_false
        {% end %}

        File.write(target, "edited clone")
        File.read(source).should eq("cloned bytes")
      end

      it "writes an empty file" do
        source = File.join(tmp_path, "empty_source.md")
        target = File.join(tmp_path, "empty_target.md")
        File.write(source, "")

        Helpers.clone_or_copy_file(source, target)

        File.size(target).should eq(0)
      end

      {% unless flag?(:win32) %}
        it "replaces a live or dangling link at the destination with a file" do
          source = File.join(tmp_path, "link_source.md")
          File.write(source, "new bytes")
          link_target = File.join(tmp_path, "link_target.md")
          File.write(link_target, "untouched")
          live_link = File.join(tmp_path, "live_link.md")
          dangling_link = File.join(tmp_path, "dangling_link.md")
          File.symlink(link_target, live_link)
          File.symlink(File.join(tmp_path, "missing.md"), dangling_link)

          Helpers.clone_or_copy_file(source, live_link)
          Helpers.clone_or_copy_file(source, dangling_link)

          {live_link, dangling_link}.each do |path|
            File.symlink?(path).should be_false
            File.read(path).should eq("new bytes")
          end
          File.read(link_target).should eq("untouched")
        end
      {% end %}

      it "raises when the source is missing, and leaves no file behind" do
        target = File.join(tmp_path, "missing_target.md")

        expect_raises(File::NotFoundError) do
          Helpers.clone_or_copy_file(File.join(tmp_path, "missing_source.md"), target)
        end
        File.exists?(target).should be_false
      end
    end
  end
end
