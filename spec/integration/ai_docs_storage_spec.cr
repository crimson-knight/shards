require "./spec_helper"
require "../../src/ai_docs_info"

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
