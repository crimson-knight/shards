require "./spec_helper"
require "../../src/keep_generated_ai_docs_out_of_git_status"

# A project folder under the spec tmp path, emptied by the unit before_each.
private def project_folder(name = "project") : String
  path = File.join(tmp_path, name)
  Dir.mkdir_p(path)
  path
end

# A minimal Git directory: the HEAD file and folders Git itself creates.
private def make_git_dir(path : String) : String
  Dir.mkdir_p(File.join(path, "refs"))
  Dir.mkdir_p(File.join(path, "objects"))
  File.write(File.join(path, "HEAD"), "ref: refs/heads/main\n")
  path
end

private def keep(project : String, list_of_paths : Array(String)) : Nil
  Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, list_of_paths).perform
end

private def exclude_lines(project : String) : Array(String)
  File.read(File.join(project, ".git", "info", "exclude")).lines
end

describe Shards::KeepGeneratedAIDocsOutOfGitStatus do
  describe "#perform" do
    it "writes the header and one anchored line per generated path" do
      project = project_folder
      make_git_dir(File.join(project, ".git"))
      keep(project, [".claude/.ai-docs-info.yml", ".claude/skills/mica--docs/",
                     ".claude/agents/mica--helper.md", ".claude/commands/mica:check.md"])
      exclude_lines(project).should eq([Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER, "/.claude/.ai-docs-info.yml", "/.claude/skills/mica--docs/",
                                        "/.claude/agents/mica--helper.md", "/.claude/commands/mica:check.md"])
    end

    it "adds only the new path under the existing header on a later install" do
      project = project_folder
      make_git_dir(File.join(project, ".git"))
      keep(project, [".claude/.ai-docs-info.yml"])
      keep(project, [".claude/.ai-docs-info.yml", ".claude/skills/beryl--docs/"])
      exclude_lines(project).should eq([Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER, "/.claude/.ai-docs-info.yml", "/.claude/skills/beryl--docs/"])
    end

    it "ends an existing last line before appending" do
      project = project_folder
      make_git_dir(File.join(project, ".git"))
      Dir.mkdir_p(File.join(project, ".git", "info"))
      File.write(File.join(project, ".git", "info", "exclude"), "/scratch/")
      keep(project, [".claude/.ai-docs-info.yml"])
      exclude_lines(project).should eq(["/scratch/", Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER, "/.claude/.ai-docs-info.yml"])
    end

    context "at the boundary of the path list" do
      it "writes nothing for an empty list" do
        project = project_folder
        make_git_dir(File.join(project, ".git"))
        keep(project, [] of String)
        File.exists?(File.join(project, ".git", "info", "exclude")).should be_false
      end

      it "writes a single path" do
        project = project_folder
        make_git_dir(File.join(project, ".git"))
        keep(project, [".claude/.ai-docs-info.yml"])
        exclude_lines(project).should eq([Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER, "/.claude/.ai-docs-info.yml"])
      end
    end

    context "just past the boundary of a usable path" do
      it "skips an empty path, a path with a line break and a path with a NUL, keeping the others" do
        project = project_folder
        make_git_dir(File.join(project, ".git"))
        keep(project, ["", ".claude/skills/x--a\nsrc/", ".claude/skills/x--b\r/", ".claude/agents/x--c\0.md",
                       ".claude/skills/x--ok/"])
        exclude_lines(project).should eq([Shards::KeepGeneratedAIDocsOutOfGitStatus::HEADER, "/.claude/skills/x--ok/"])
      end

      it "writes nothing when no path is usable" do
        project = project_folder
        make_git_dir(File.join(project, ".git"))
        keep(project, ["", "a\nb"])
        File.exists?(File.join(project, ".git", "info", "exclude")).should be_false
      end
    end

    context "just past the boundary of a writable exclude file" do
      it "logs and returns when info is a file, leaving it unchanged" do
        project = project_folder
        make_git_dir(File.join(project, ".git"))
        File.write(File.join(project, ".git", "info"), "not a folder")
        keep(project, [".claude/.ai-docs-info.yml"])
        File.read(File.join(project, ".git", "info")).should eq("not a folder")
      end
    end
  end

  describe "#exclude_file_path" do
    it "names info/exclude inside a .git folder" do
      project = project_folder
      make_git_dir(File.join(project, ".git"))
      Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path
        .should eq(File.join(project, ".git", "info", "exclude"))
    end

    context "at the boundary of a work tree root" do
      it "follows a linked worktree's .git file to the shared commondir" do
        project = project_folder
        common = make_git_dir(File.join(tmp_path, "main.git"))
        linked = make_git_dir(File.join(common, "worktrees", "project"))
        File.write(File.join(linked, "commondir"), "../..\n")
        File.write(File.join(project, ".git"), "gitdir: #{linked}\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path
          .should eq(File.join(common, "info", "exclude"))
      end

      it "follows a submodule's relative gitdir without a commondir" do
        project = project_folder
        module_dir = make_git_dir(File.join(tmp_path, "modules", "project"))
        File.write(File.join(project, ".git"), "gitdir: ../modules/project\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path
          .should eq(File.join(module_dir, "info", "exclude"))
      end

      it "reads a gitdir written with no space after the colon" do
        project = project_folder
        module_dir = make_git_dir(File.join(tmp_path, "modules", "tight"))
        File.write(File.join(project, ".git"), "gitdir:#{module_dir}")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path
          .should eq(File.join(module_dir, "info", "exclude"))
      end
    end

    context "just past the boundary of a work tree root" do
      it "is nil without a .git entry" do
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project_folder, [] of String).exclude_file_path.should be_nil
      end

      it "is nil for a .git file whose gitdir is empty, and perform creates nothing" do
        project = project_folder
        File.write(File.join(project, ".git"), "gitdir:   \n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [".claude/.ai-docs-info.yml"]).exclude_file_path.should be_nil
        keep(project, [".claude/.ai-docs-info.yml"])
        Dir.exists?(File.join(project, "info")).should be_false
      end

      it "is nil for a .git file that does not start with gitdir:" do
        project = project_folder
        File.write(File.join(project, ".git"), "not a pointer\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path.should be_nil
      end

      it "is nil for an empty .git file" do
        project = project_folder
        File.write(File.join(project, ".git"), "")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path.should be_nil
      end

      it "is nil when gitdir names a folder that does not exist" do
        project = project_folder
        File.write(File.join(project, ".git"), "gitdir: #{File.join(tmp_path, "missing")}\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path.should be_nil
      end

      it "is nil when gitdir names a folder that is not a Git directory" do
        project = project_folder
        plain = File.join(tmp_path, "plain")
        Dir.mkdir_p(plain)
        File.write(File.join(project, ".git"), "gitdir: #{plain}\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path.should be_nil
      end

      it "is nil when the commondir file is empty" do
        project = project_folder
        linked = make_git_dir(File.join(tmp_path, "main.git", "worktrees", "project"))
        File.write(File.join(linked, "commondir"), "\n")
        File.write(File.join(project, ".git"), "gitdir: #{linked}\n")
        Shards::KeepGeneratedAIDocsOutOfGitStatus.new(project, [] of String).exclude_file_path.should be_nil
      end
    end
  end

  describe "#pattern_for" do
    keeper = Shards::KeepGeneratedAIDocsOutOfGitStatus.new(".", [] of String)

    it "anchors a plain path at the repository root" do
      keeper.pattern_for(".claude/skills/mica--docs/").should eq("/.claude/skills/mica--docs/")
    end

    context "at the boundary of a plain path" do
      it "anchors a one-character path" do
        keeper.pattern_for("a").should eq("/a")
      end

      it "keeps characters gitignore(5) reads literally, such as : and ]" do
        keeper.pattern_for(".claude/commands/mica:check].md").should eq("/.claude/commands/mica:check].md")
      end
    end

    context "just past the boundary of a plain path" do
      it "escapes the gitignore(5) wildcard and escape characters" do
        keeper.pattern_for(%q(.claude/skills/a*b?c[d]\e/)).should eq(%q(/.claude/skills/a\*b\?c\[d]\\e/))
      end

      it "escapes a trailing space, which gitignore(5) would otherwise drop" do
        keeper.pattern_for(".claude/agents/x ").should eq(%q(/.claude/agents/x\ ))
      end

      it "refuses an empty path" do
        expect_raises(ArgumentError, "An exclude pattern needs a path on one line, got \"\"") { keeper.pattern_for("") }
      end

      it "refuses a path holding a line break, which would add a second rule" do
        expect_raises(ArgumentError, %q(got ".claude/skills/a\nsrc/")) { keeper.pattern_for(".claude/skills/a\nsrc/") }
      end

      it "refuses a path holding a carriage return or NUL" do
        expect_raises(ArgumentError, "An exclude pattern needs a path on one line") { keeper.pattern_for("a\rb") }
        expect_raises(ArgumentError, "An exclude pattern needs a path on one line") { keeper.pattern_for("a\0b") }
      end
    end
  end
end
