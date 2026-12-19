require "./spec_helper"
require "json"
require "../../src/ai_docs_info"
require "../../src/keep_generated_ai_docs_out_of_git_status"

private def with_docs_storage_fixture(&)
  create_path_repository "storage_docs", "1.0.0"
  source = create_file("storage_docs", ".claude/skills/probe/payload.png", "upstream payload")
  metadata = {dependencies: {storage_docs: {path: rel_path(:storage_docs)}}}

  with_shard(metadata) do
    run "shards install --local --skip-ai-assistant"
    destination = File.join(application_path, ".claude/skills/storage_docs--probe/payload.png")
    yield source, destination
  end
end

describe "Shards::AIDocsInstaller" do
  describe "#install" do
    it "installs dependency documentation and records its checksum" do
      with_docs_storage_fixture do |source, destination|
        File.read(destination).should eq(File.read(source))
        tracker = Shards::AIDocsInfo.new(File.join(application_path, ".claude/.ai-docs-info.yml"))
        tracker.shards["storage_docs"].files[".claude/skills/storage_docs--probe/payload.png"].installed_checksum.should eq(Shards::AIDocsInfo.checksum_file(source))
      end
    end

    context "at the boundary of an unchanged payload" do
      it "preserves unchanged documentation timestamps on a frozen install" do
        with_docs_storage_fixture do |source, destination|
          File.touch(destination, Time.unix(1_700_000_000))
          before = File.info(destination).modification_time
          run "shards install --frozen --local --skip-ai-assistant"
          File.info(destination).modification_time.should eq(before)
          File.read(destination).should eq(File.read(source))
        end
      end
    end

    context "just past the boundary of installed documentation" do
      it "reports an unknown shard without changing an installed payload" do
        with_docs_storage_fixture do |source, destination|
          ex = expect_raises(FailedCommand) { run "shards ai-docs update storage_docs_missing --no-color" }
          ex.stdout.should contain(%(Shard "storage_docs_missing" is not installed))
          File.read(destination).should eq(File.read(source))
        end
      end
    end
  end

  it "preserves identical documentation when a forced update resets its tracker" do
    with_docs_storage_fixture do |source, destination|
      File.touch(destination, Time.unix(1_700_000_000))
      before = File.info(destination).modification_time
      run "shards ai-docs update storage_docs"
      File.info(destination).modification_time.should eq(before)
      File.read(destination).should eq(File.read(source))
    end
  end

  it "updates untouched documentation when upstream bytes change" do
    with_docs_storage_fixture do |source, destination|
      File.write(source, "new upstream payload")
      run "shards install --frozen --local --skip-ai-assistant"
      File.read(destination).should eq("new upstream payload")
    end
  end

  it "preserves local modifications across repeated installs" do
    with_docs_storage_fixture do |source, destination|
      File.write(destination, "local customization")
      File.write(source, "new upstream payload")
      run "shards install --frozen --local --skip-ai-assistant"
      File.read(destination).should eq("local customization")
      File.read("#{destination}.upstream").should eq("new upstream payload")
      run "shards install --frozen --local --skip-ai-assistant"
      File.read(destination).should eq("local customization")
    end
  end

  it "preserves an unchanged upstream comparison file across repeated installs" do
    with_docs_storage_fixture do |source, destination|
      File.write(destination, "local customization")
      run "shards install --frozen --local --skip-ai-assistant"
      comparison = "#{destination}.upstream"
      File.touch(comparison, Time.unix(1_700_000_000))
      before = File.info(comparison).modification_time
      run "shards install --frozen --local --skip-ai-assistant"
      File.read(destination).should eq("local customization")
      File.info(comparison).modification_time.should eq(before)
      File.read(comparison).should eq(File.read(source))
    end
  end

  it "overwrites customized documentation only when an update is explicitly forced" do
    with_docs_storage_fixture do |source, destination|
      File.write(destination, "local customization")
      run "shards ai-docs update storage_docs"
      File.read(destination).should eq(File.read(source))
    end
  end
end

describe Shards::AIDocsInfo do
  describe "#load" do
    it "migrates a Windows agent key before comparing local and upstream edits" do
      create_path_repository "agent_docs", "1.0.0"
      source = create_file("agent_docs", ".claude/agents/test.md", "first")
      with_shard({dependencies: {agent_docs: {path: rel_path(:agent_docs)}}}) do
        run "shards install --local --skip-ai-assistant"
        tracker_path = File.join(application_path, ".claude/.ai-docs-info.yml")
        tracker = Shards::AIDocsInfo.new(tracker_path)
        entry = tracker.shards["agent_docs"]
        portable = ".claude/agents/agent_docs--test.md"
        destination = File.join(application_path, portable)
        File.read(destination).should eq("first")
        entry.files = entry.files.transform_keys { |key| "\\" + key.tr("/", "\\") }
        entry.files.has_key?("\\.claude\\agents\\agent_docs--test.md").should be_true
        tracker.save
        File.write(destination, "my edit")
        File.write(source, "second")

        run "shards install --frozen --local --skip-ai-assistant"
        File.read(destination).should eq("my edit")
        File.read("#{destination}.upstream").should eq("second")
        migrated = Shards::AIDocsInfo.new(tracker_path).shards["agent_docs"].files
        migrated.keys.should eq([portable])
        migrated[portable].user_modified?.should be_true
        saved = File.read(tracker_path)
        run "shards install --frozen --local --skip-ai-assistant"
        File.read(destination).should eq("my edit")
        File.read("#{destination}.upstream").should eq("second")
        File.read(tracker_path).should eq(saved)

        run "shards ai-docs reset agent_docs #{portable}"
        File.read(destination).should eq("second")
        File.exists?("#{destination}.upstream").should be_false
        reset = Shards::AIDocsInfo.new(tracker_path).shards["agent_docs"].files
        reset[portable].user_modified?.should be_false
        reset[portable].installed_checksum.should eq(Shards::AIDocsInfo.checksum_file(source))
        ex = expect_raises(FailedCommand) { run "shards ai-docs reset agent_docs #{portable} --no-color" }
        ex.stdout.should contain("No upstream version available for #{portable}")
        File.read(destination).should eq("second")
      end
    end

    context "at the boundary of an unprefixed Windows key" do
      it "retains the original checksum for a portable lookup" do
        with_docs_storage_fixture do |source, _destination|
          tracker_path = File.join(application_path, ".claude/.ai-docs-info.yml")
          tracker = Shards::AIDocsInfo.new(tracker_path)
          entry = tracker.shards["storage_docs"]
          entry.files = entry.files.transform_keys(&.tr("/", "\\"))
          tracker.save
          loaded = Shards::AIDocsInfo.new(tracker_path).shards["storage_docs"]
          loaded.files[".claude/skills/storage_docs--probe/payload.png"].installed_checksum.should eq(Shards::AIDocsInfo.checksum_file(source))
        end
      end
    end

    context "just past the boundary of a readable tracker" do
      it "reports an absent file on explicit load" do
        tracker = Shards::AIDocsInfo.new(File.join(application_path, "absent.yml"))
        tracker.shards.empty?.should be_true
        expect_raises(File::NotFoundError, /absent.yml/) { tracker.load }
      end
    end
  end
end

describe "AI documentation exclusions" do
  it "excludes configured skill folders and agents with either separator, preserving neighbors" do
    create_path_repository "filtered_docs", "1.0.0"
    create_file("filtered_docs", ".claude/skills/private/SKILL.md", "internal")
    create_file("filtered_docs", ".claude/skills/local/SKILL.md", "local")
    create_file("filtered_docs", ".claude/skills/public/SKILL.md", "published")
    create_file("filtered_docs", ".claude/agents/private.md", "internal")
    create_file("filtered_docs", ".claude/agents/public.md", "published")
    File.open(File.join(git_path("filtered_docs"), "shard.yml"), "a") do |file|
      file.puts "ai_docs:"
      file.puts "  exclude:"
      file.puts "    - .claude/skills/private/"
      file.puts "    - '.claude\\skills\\local\\'"
      file.puts "    - .claude/agents/private.md"
    end
    with_shard({dependencies: {filtered_docs: {path: rel_path(:filtered_docs)}}}) do
      run "shards install --local --skip-ai-assistant"
      File.exists?(".claude/skills/filtered_docs--private/SKILL.md").should be_false
      File.exists?(".claude/skills/filtered_docs--local/SKILL.md").should be_false
      File.read(".claude/skills/filtered_docs--public/SKILL.md").should eq("published")
      File.exists?(".claude/agents/filtered_docs--private.md").should be_false
      File.read(".claude/agents/filtered_docs--public.md").should eq("published")
      tracker = Shards::AIDocsInfo.new(File.join(application_path, ".claude/.ai-docs-info.yml"))
      tracker.shards["filtered_docs"].files.keys.sort!.should eq([
        ".claude/agents/filtered_docs--public.md",
        ".claude/skills/filtered_docs--public/SKILL.md",
      ])
    end
  end
end

struct BundledCommand
  include JSON::Serializable

  getter command : String
  @[JSON::Field(key: "args")]
  getter list_of_arguments : Array(String)

  def initialize(@command : String, @list_of_arguments : Array(String))
  end
end

struct BundledServers
  include JSON::Serializable

  @[JSON::Field(key: "mcpServers")]
  getter servers_by_key : Hash(String, BundledCommand)

  def initialize(@servers_by_key : Hash(String, BundledCommand))
  end
end

private def install_bundled_command(command : String, arguments : Array(String)) : BundledCommand
  create_path_repository "bundled", "1.0.0"
  servers = BundledServers.new({"example" => BundledCommand.new(command, arguments)})
  create_file("bundled", ".mcp.json", servers.to_json)
  with_shard({dependencies: {bundled: {path: rel_path(:bundled)}}}) do
    run "shards install --local --skip-ai-assistant"
    BundledServers.from_json(File.read(".mcp-shards.json")).servers_by_key["bundled/example"]
  end
end

describe "Shards::AIDocsInstaller" do
  describe "#install_mcp_config" do
    it "namespaces a command and resolves only relative arguments" do
      server = install_bundled_command("./tool", ["./data", "--help", "file"])
      server.command.should eq(File.join("lib", "bundled", "tool"))
      server.list_of_arguments.should eq([File.join("lib", "bundled", "data"), "--help", "file"])
    end

    context "at the boundary of relative references" do
      it "distinguishes a parent path from a dot-prefixed filename" do
        server = install_bundled_command("runner", ["../shared", ".config", "..local"])
        server.command.should eq("runner")
        server.list_of_arguments.should eq([File.join("lib", "shared"), ".config", "..local"])
      end
    end

    context "just past the boundary of a readable configuration" do
      it "warns and leaves the server unconfigured after malformed input" do
        create_path_repository "broken_docs", "1.0.0"
        create_file("broken_docs", ".mcp.json", "{")
        with_shard({dependencies: {broken_docs: {path: rel_path(:broken_docs)}}}) do
          output = run "shards install --local --skip-ai-assistant --no-color"
          output.should contain("Failed to parse .mcp.json from broken_docs")
          File.exists?(".mcp-shards.json").should be_false
          ex = expect_raises(FailedCommand) { run "shards mcp start --no-color" }
          ex.stdout.should contain("No MCP servers configured")
        end
      end
    end
  end
end

private def with_git_docs_fixture(&)
  create_path_repository "git_docs", "1.0.0"
  create_file("git_docs", ".claude/skills/probe/SKILL.md", "probe")
  create_file("git_docs", ".claude/agents/helper.md", "helper")
  create_file("git_docs", "CLAUDE.md", "context")
  # `:` in the installed command name is not a legal Windows file name character.
  {% unless flag?(:win32) %}
    create_file("git_docs", ".claude/commands/check.md", "check")
  {% end %}
  with_shard({dependencies: {git_docs: {path: rel_path(:git_docs)}}}) do
    yield
  end
end

private def generated_patterns
  [
    "/.claude/.ai-docs-info.yml",
    "/.claude/skills/git_docs--probe/",
    "/.claude/agents/git_docs--helper.md",
    "/.claude/skills/git_docs--docs/",
  ] + {% if flag?(:win32) %} [] of String {% else %} ["/.claude/commands/git_docs:check.md"] {% end %}
end

private def claude_status_lines
  run("git status --porcelain --untracked-files=all").lines.select(&.includes?(".claude"))
end

describe "AI documentation and Git status" do
  it "writes every generated path to the exclude file of a work tree root" do
    with_git_docs_fixture do
      run "git init --quiet"
      run "shards install --local --skip-ai-assistant"
      exclude = File.read(".git/info/exclude")
      exclude.should contain(Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER)
      generated_patterns.each { |pattern| exclude.lines.should contain(pattern) }
      claude_status_lines.should be_empty
    end
  end

  it "keeps a user's own untracked file under .claude visible" do
    with_git_docs_fixture do
      run "git init --quiet"
      run "shards install --local --skip-ai-assistant"
      File.write(".claude/notes.md", "mine")
      claude_status_lines.should eq(["?? .claude/notes.md"])
    end
  end

  context "at the boundary of a repeated install" do
    it "leaves the exclude file unchanged when nothing new was generated" do
      with_git_docs_fixture do
        run "git init --quiet"
        run "shards install --local --skip-ai-assistant"
        File.touch(".git/info/exclude", Time.unix(1_700_000_000))
        before = File.read(".git/info/exclude")
        run "shards install --frozen --local --skip-ai-assistant"
        File.read(".git/info/exclude").should eq(before)
        File.info(".git/info/exclude").modification_time.should eq(Time.unix(1_700_000_000))
        before.lines.count(Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER).should eq(1)
      end
    end
  end

  it "keeps the developer's own exclude lines and appends after them" do
    with_git_docs_fixture do
      run "git init --quiet"
      File.write(".git/info/exclude", "# mine\n/scratch/")
      run "shards install --local --skip-ai-assistant"
      lines = File.read(".git/info/exclude").lines
      lines[0..1].should eq(["# mine", "/scratch/"])
      lines[2].should eq(Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER)
      lines[3..].sort.should eq(generated_patterns.sort)
    end
  end

  it "writes to the shared exclude file when the project is a linked worktree" do
    main = File.join(tmp_path, "git_docs_main")
    with_git_docs_fixture do
      Shards::Helpers.rm_rf(main)
      Dir.mkdir_p(main)
      Dir.cd(main) do
        run "git init --quiet"
        run "git -c user.name=Spec -c user.email=spec@example.com commit --quiet --allow-empty --no-gpg-sign -m base"
        run "git worktree add --quiet #{Process.quote(application_path)}/linked"
      end
      Dir.cd(File.join(application_path, "linked")) do
        File.write("shard.yml", File.read(File.join(application_path, "shard.yml")).gsub("../../spec", "../../../spec"))
        run "shards install --local --skip-ai-assistant"
        generated_patterns.each { |pattern| File.read(File.join(main, ".git/info/exclude")).lines.should contain(pattern) }
        claude_status_lines.should be_empty
      end
    ensure
      Shards::Helpers.rm_rf(main)
    end
  end

  it "writes newly generated paths when ai-docs update reinstalls a shard" do
    with_git_docs_fixture do
      run "shards install --local --skip-ai-assistant"
      run "git init --quiet"
      run "shards ai-docs update git_docs"
      generated_patterns.each { |pattern| File.read(".git/info/exclude").lines.should contain(pattern) }
      claude_status_lines.should be_empty
    end
  end

  context "just past the boundary of a work tree root" do
    it "installs without creating Git data when the project is not a work tree root" do
      with_git_docs_fixture do
        run "shards install --local --skip-ai-assistant"
        File.exists?(".claude/skills/git_docs--probe/SKILL.md").should be_true
        File.exists?(".git").should be_false
      end
    end
  end
end
