require "./spec_helper"
require "log/spec"
require "../../src/commands/docs"

private alias Answer = Shards::Commands::Docs::ServedSite::Answer

private HTML_TYPE = "text/html; charset=utf-8"
private MAIN      = %(<div class="main-content">)
private ERROR     = "In src/a.cr:1:1\n\n 1 | &lt;broken&gt;\nError: undefined"

private def alert(error : String, shown : String = "This is the last documentation that could be built.") : String
  %(<div role="alert" style="margin: 16px 0; padding: 12px 16px; border: 2px solid #c62828; border-radius: 6px; background: #fff5f5; color: #5f1111">\n) +
    "<strong>The documentation could not be built from the present files.</strong> #{shown} Correct the error and refresh.\n" +
    %(<pre style="margin: 12px 0 0; padding: 0; border: 0; background: none; color: inherit; overflow: auto">#{error}</pre>\n</div>)
end

private def error_alone(error : String) : Answer
  head = %(<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Documentation error</title></head>)
  body = %(<body style="font-family: sans-serif; margin: 24px">\n#{alert(error, "There is no documentation for this page yet.")}\n</body>)
  Answer.new(:internal_server_error, HTML_TYPE, %(<!DOCTYPE html>\n<html lang="en">\n#{head}\n#{body}\n</html>))
end

# Stands in for `crystal docs`: its site is a plain copy of the project, so the
# right answer for each state of the project is known without a build.
private class CopiedSite
  FILES = ["src/a.cr", "src/b.cr", "README.md", "shard.yml", "docs-theme/style.css", ".claude/CLAUDE.md"]

  getter project : String = File.join(tmp_path, "project")
  getter folder : String = File.join(tmp_path, "served")
  @site : Shards::Commands::Docs::ServedSite? = nil

  getter builds = 0_u32
  property before_reading : Proc(Nil) = -> { }
  property while_building : Proc(Nil) = -> { }

  # What the last build read.
  getter read_files = [] of {String, String}

  def site : Shards::Commands::Docs::ServedSite
    @site ||= new_site(Shards::Commands::Docs::ServedSite)
  end

  def new_site(kind : T.class, arguments = [] of String) : T forall T
    kind.new(@project, Shards::Commands::Docs::Options.new(["--serve"] + arguments).watched, @folder) do |output_dir|
      @builds += 1
      @before_reading.call
      files = @read_files = present_files
      @while_building.call
      if files.any? { |_, text| text == "broken" }
        raise Shards::Error.new("A note.\nIn \e[4msrc/a.cr:1:1\e[0m\n\n\e[2m 1 | \e[0m<broken>\n\e[33;1mError: undefined\e[0m")
      end
      write(File.join(output_dir, "index.html"), page(files))
      write(File.join(output_dir, "b page.html"), "<body>b</body>") if files.any? { |name, _| name == "src/b.cr" }
      write(File.join(output_dir, "logo.png"), "logo")
      write(File.join(output_dir, "css/style.css"), files.to_h.fetch("docs-theme/style.css", ""))
    end
  end

  # What a fresh build shows now, with the folders and links of `src`.
  def present_files : Array({String, String})
    list = (FILES + [".mcp.json"]).compact_map do |name|
      file = File.join(@project, name)
      {name, File.read(file)} if File.exists?(file)
    end
    list << {"src/empty", "folder"} if Dir.exists?(File.join(@project, "src/empty"))
    list << {"src/alias", "link"} if File.symlink?(File.join(@project, "src/alias"))
    list
  end

  # The paths of the project that `present_state` finds, folders too. A Mac
  # finds `README.md` under its second spelling as well.
  def found(site : Shards::Commands::Docs::ServedSite) : Array(String)
    state = site.present_state.reject { |_, entry| entry == "missing" }
    state.keys.map { |path| Path[path].relative_to(@project).to_posix.to_s }.reject("Readme.md").sort!
  end

  def page(files : Array({String, String}) = present_files) : String
    %(<body>#{MAIN}#{files.join { |name, text| "[#{name}: #{text}]" }}</div></body>)
  end

  # The answer for `/` when *files* are those of the last good build, if there
  # was one, and *error* came since.
  def index(files : Array({String, String})?, error : String? = nil) : Answer
    return error_alone(error || "") unless files
    Answer.new(:ok, HTML_TYPE, error ? page(files).sub(MAIN, "#{MAIN}\n#{alert(error)}") : page(files))
  end

  # The same for `/b%20page.html`, which is there with `src/b.cr`.
  def second_page(files : Array({String, String})?, error : String? = nil) : Answer
    if files.try(&.any? { |name, _| name == "src/b.cr" })
      Answer.new(:ok, HTML_TYPE, error ? "#{alert(error)}\n<body>b</body>" : "<body>b</body>")
    else
      error ? error_alone(error) : Answer.new(:not_found, "text/plain; charset=utf-8", "This path is not in the documentation.\n")
    end
  end

  def set(name : String, text : String?) : Nil
    file = File.join(@project, name)
    text ? write(file, text) : File.delete?(file)
  end

  private def write(file : String, text : String) : Nil
    Dir.mkdir_p(File.dirname(file))
    File.write(file, text)
  end
end

# A project whose files disappear after they were listed.
private class VanishingSite < Shards::Commands::Docs::ServedSite
  private def folder?(path : String) : Bool
    return false unless super
    Dir.delete(path) if File.basename(path) == "gone"
    true
  end

  protected def digest(file : String) : String
    File.delete(file) if file.ends_with?("gone.cr")
    super
  end
end

# The first attempt to remove the old site finds it in use.
private class BusySite < Shards::Commands::Docs::ServedSite
  @busy = true

  private def removal_error(folder : String) : File::Error?
    return super unless @busy
    @busy = false
    File::Error.new("In use", file: folder)
  end
end

# A site with a *fault*, once, when the listing of its files comes to `css`.
private class UnlistedSite < Shards::Commands::Docs::ServedSite
  property fault : Proc(String, Nil)? = nil

  protected def names_below(folder : String) : Set(String)
    if folder.ends_with?("css") && (fault = @fault)
      @fault = nil
      fault.call(folder)
    end
    super
  end
end

# Every sequence of three out of *count* moves, in one row without repetition.
private def rows_of_three(count : UInt8) : Array(UInt8)
  seen = Set({UInt8, UInt8, UInt8}).new
  row = [0_u8, 0_u8]
  while move = (0_u8...count).reverse_each.find { |candidate| seen.add?({row[-2], row[-1], candidate}) }
    row << move
  end
  row
end

private def without_log(& : -> T) : T forall T
  level = Shards::Log.level
  Shards::Log.level = ::Log::Severity::None
  yield
ensure
  Shards::Log.level = level if level
end

module Shards::Commands
  describe Docs::ServedSite do
    describe ".current?" do
      it "is true for the same files with the same content" do
        Docs::ServedSite.current?({"README.md" => "a1"}, {"README.md" => "a1"}).should be_true
        Docs::ServedSite.current?({} of String => String, {} of String => String).should be_true
      end

      it "is false after each kind of change, and before the first build" do
        recorded = {"README.md" => "a1", "src/a.cr" => "b2"}
        {
          "added"    => recorded.merge({"src/b.cr" => "c3"}),
          "removed"  => {"README.md" => "a1"},
          "renamed"  => {"README.md" => "a1", "src/b.cr" => "b2"},
          "changed"  => recorded.merge({"src/a.cr" => "b3"}),
          "exchange" => {"README.md" => "b2", "src/a.cr" => "a1"},
        }.each_value do |present|
          Docs::ServedSite.current?(recorded, present).should be_false
        end
        Docs::ServedSite.current?(nil, recorded).should be_false
      end
    end

    describe "#present_state" do
      it "tells for each path what it is, its content and the time of its last change" do
        copied = CopiedSite.new
        copied.set("README.md", "garage")
        copied.set("src/a.cr", "a")
        copied.set("lib/other/src/other.cr", "other")
        copied.set("notes.txt", "note")
        time = Time.utc(2026, 12, 29, 1, 2, 3)
        File.touch(File.join(copied.project, "README.md"), time)

        copied.found(copied.site).should eq(["README.md", "src", "src/a.cr"])
        state = copied.site.present_state
        state[File.join(copied.project, "README.md")].should eq("file #{Digest::SHA256.hexdigest("garage")}, #{time.to_unix_ns}")
        state[File.join(copied.project, "src")].should match(/\ADirectory, \d+\z/)
        state[File.join(copied.project, "shard.yml")].should eq("missing")
      end

      it "changes when a file is saved again with the same text" do
        copied = CopiedSite.new
        copied.set("README.md", "garage")
        before = copied.site.present_state
        copied.site.present_state.should eq(before)

        File.touch(File.join(copied.project, "README.md"), Time.utc(2026, 1, 1))
        copied.site.present_state.should_not eq(before)
      end

      it "includes hidden files, the lock, both README names and agent files" do
        copied = CopiedSite.new
        names = [
          "src/.hidden.cr", "src/deep/er/a.cr", "docs-theme/fonts/a.css", "shard.lock", ".mcp.json", ".claude/settings.json",
          ".claude/agents/a.md", ".claude/skills/a/SKILL.md", ".claude/commands/a.md",
        ]
        names.each { |name| copied.set(name, name) }
        folders = [
          "src", "src/deep", "src/deep/er", "docs-theme", "docs-theme/fonts", ".claude/agents", ".claude/skills", ".claude/skills/a",
          ".claude/commands",
        ]

        copied.found(copied.site).should eq((names + folders).sort!)
        copied.set("Readme.md", "garage")
        copied.site.present_state[File.join(copied.project, "Readme.md")].should start_with("file ")
      end

      it "includes a source file and a prelude from the command line, also before they exist" do
        copied = CopiedSite.new
        ["extra/named.cr", "extra/pre.cr", "docs/old.html", "extra/other.cr"].each { |name| copied.set(name, name) }
        arguments = ["-D", "docs", "extra/named.cr", "--prelude=./extra/pre", "gone.cr"]
        site = copied.new_site(Docs::ServedSite, arguments)

        copied.found(site).should eq(["extra/named.cr", "extra/pre.cr"])
        copied.set("gone.cr", "back")
        copied.found(site).should eq(["extra/named.cr", "extra/pre.cr", "gone.cr"])
      end

      it "calls a file missing that is removed while the files are read" do
        copied = CopiedSite.new
        copied.set("src/a.cr", "a")
        copied.set("src/gone.cr", "gone")
        state = copied.new_site(VanishingSite).present_state

        state[File.join(copied.project, "src", "a.cr")].should start_with("file ")
        state[File.join(copied.project, "src", "gone.cr")].should eq("File::NotFoundError")
      end

      it "continues with the next input when a folder disappears before it is opened" do
        copied = CopiedSite.new
        Dir.mkdir_p(File.join(copied.project, "src", "gone"))
        copied.set("shard.yml", "garage")
        site = copied.new_site(VanishingSite)

        copied.found(site).should eq(["shard.yml", "src", "src/gone"])
        copied.found(site).should eq(["shard.yml", "src"])
      end

      it "tells an empty folder from a missing one" do
        copied = CopiedSite.new
        before = copied.site.present_state
        Dir.mkdir_p(File.join(copied.project, "src"))

        copied.found(copied.site).should eq(["src"])
        copied.site.present_state.should_not eq(before)
      end

      {% unless flag?(:win32) %}
        it "enters a linked folder under each of its names, and a loop once" do
          copied = CopiedSite.new
          copied.set("shared/a.cr", "a")
          copied.set("src/main.cr", "main")
          File.symlink(File.join(copied.project, "shared"), File.join(copied.project, "src/first"))
          File.symlink(File.join(copied.project, "shared"), File.join(copied.project, "src/second"))
          File.symlink(File.join(copied.project, "src"), File.join(copied.project, "src/loop"))
          File.symlink("itself", File.join(copied.project, "src/itself"))
          File.symlink("nowhere", File.join(copied.project, "src/broken"))

          copied.found(copied.site).should eq([
            "src", "src/broken", "src/first", "src/first/a.cr", "src/itself", "src/loop", "src/main.cr", "src/second", "src/second/a.cr",
          ])
          state = copied.site.present_state
          state[File.join(copied.project, "src/broken")].should eq("link to nowhere, missing")
          state[File.join(copied.project, "src/second")].should match(/\Alink to .*\/shared, Directory, \d+\z/)
        end
      {% end %}
    end

    describe "#answer" do
      it "answers a page and its files with their content type" do
        copied = CopiedSite.new
        copied.set("README.md", "garage")
        copied.set("docs-theme/style.css", "a {}")

        answer = copied.site.answer("/")
        answer.status.should eq(HTTP::Status::OK)
        answer.content_type.should eq("text/html; charset=utf-8")
        answer.body.should eq(copied.page([{"README.md", "garage"}, {"docs-theme/style.css", "a {}"}]))
        copied.site.answer("/index.html").should eq(answer)
        copied.site.answer("/css/style.css").should eq(Answer.new(:ok, "text/css; charset=utf-8", "a {}"))
        copied.site.answer("/logo.png").should eq(Answer.new(:ok, "application/octet-stream", "logo"))
        copied.builds.should eq(1)
      end

      it "leaves the check to pages: a stylesheet comes from the finished site" do
        copied = CopiedSite.new
        copied.set("docs-theme/style.css", "a {}")
        copied.site.answer("/")
        copied.set("docs-theme/style.css", "b {}")

        copied.site.answer("/css/style.css").body.should eq("a {}")
        copied.site.answer("/missing/")
        copied.site.answer("/css/style.css").body.should eq("b {}")
      end

      it "answers a page that a later build adds, by its encoded name, until it is removed" do
        copied = CopiedSite.new
        copied.site.answer("/b%20page.html").status.should eq(HTTP::Status::NOT_FOUND)

        copied.set("src/b.cr", "b")
        copied.site.answer("/b%20page.html").should eq(Answer.new(:ok, "text/html; charset=utf-8", "<body>b</body>"))

        copied.set("src/a.cr", "broken")
        without_log { copied.site.answer("/b%20page.html") }.should eq(copied.second_page([{"src/b.cr", "b"}], ERROR))
        copied.set("src/a.cr", nil)

        copied.set("src/b.cr", nil)
        copied.site.answer("/b%20page.html").status.should eq(HTTP::Status::NOT_FOUND)
      end

      it "answers 404 for a path outside the finished site" do
        copied = CopiedSite.new
        copied.set("shard.yml", "secret")
        copied.site.answer("/")
        {
          "/missing.html", "/css", "/css/", "/../project/shard.yml", "/%2e%2e/%2e%2e/project/shard.yml", "/..%2fproject%2fshard.yml",
          "/css/../index.html", "/css%5cstyle.css", "//index.html", File.join(copied.project, "shard.yml"), "/index.html%00", "/%ff",
        }.each do |path|
          copied.site.answer(path).should eq(
            Answer.new(:not_found, "text/plain; charset=utf-8", "This path is not in the documentation.\n"))
        end
      end

      it "shows the compile error above the last site until the repair" do
        without_log do
          copied = CopiedSite.new
          copied.set("src/a.cr", "good")
          good = copied.site.answer("/")
          copied.set("src/a.cr", "broken")

          copied.site.answer("/").should eq(copied.index([{"src/a.cr", "good"}], ERROR))
          copied.site.answer("/css/style.css").body.should eq("")

          copied.set("src/a.cr", "repaired")
          copied.site.answer("/").body.should eq(copied.page([{"src/a.cr", "repaired"}]))
          copied.set("src/a.cr", "broken")
          copied.site.answer("/")
          builds = copied.builds
          sleep 20.milliseconds # The time of a file on Windows moves in steps.
          copied.set("src/a.cr", "repaired")
          copied.site.answer("/").body.should eq(copied.page([{"src/a.cr", "repaired"}]))
          copied.builds.should eq(builds + 1)
          good.body.should contain("good")
        end
      end

      it "answers 500 with the error alone while no page exists, and tries again at each refresh" do
        without_log do
          copied = CopiedSite.new
          copied.set("src/a.cr", "broken")

          2.times do
            copied.site.answer("/").should eq(error_alone(ERROR))
          end
          copied.builds.should eq(2)
          copied.site.answer("/css/style.css").status.should eq(HTTP::Status::NOT_FOUND)
        end
      end

      it "reports a build that wrote no index page, and an error of the file system, in the terminal too" do
        {
          "crystal docs wrote no index.html" => ->(folder : String) { Dir.mkdir_p(folder); nil },
          "disk full"                        => Proc(String, Nil).new { raise IO::Error.new("disk full") },
        }.each do |message, build|
          site = Docs::ServedSite.new(tmp_path, [] of String, File.join(tmp_path, "served"), &build)

          ::Log.capture("shards") do |logs|
            answer = site.answer("/")
            answer.status.should eq(HTTP::Status::INTERNAL_SERVER_ERROR)
            answer.body.should contain(">#{message}</pre>")
            logs.check(:error, message)
          end
        end
      end

      it "starts the message at the compiler's first error" do
        without_log do
          {
            "A note.\nSyntax error in src/a.cr:1: end" => "Syntax error in src/a.cr:1: end",
            "A note.\nError: no file\nIn src/a.cr:1:1" => "Error: no file\nIn src/a.cr:1:1",
            "A note.\nIt stopped.\n"                   => "A note.\nIt stopped.",
          }.each do |output, message|
            site = Docs::ServedSite.new(tmp_path, [] of String, File.join(tmp_path, "served")) { raise Shards::Error.new(output) }

            site.answer("/").body.should contain(">#{message}</pre>")
          end
        end
      end

      it "shows the error in the main content of Crystal's pages, and at the very top of the others" do
        without_log do
          agent_pages = {
            "agent-files/comment.html"  => "<!-- <body> --><h1>Demo</h1>",
            "agent-files/hidden.html"   => "<!-- #{MAIN} --><h1>Demo</h1>",
            "agent-files/body.html"     => "<!DOCTYPE html><BODY class=\"a\"><h1>Demo</h1></BODY>",
            "agent-files/fragment.html" => "<h1>Demo</h1>",
          }
          failing = false
          site = Docs::ServedSite.new(tmp_path, ["shard.yml"], File.join(tmp_path, "served")) do |output_dir|
            raise Shards::Error.new("Error: stopped") if failing
            Dir.mkdir_p(File.join(output_dir, "agent-files"))
            File.write(File.join(output_dir, "index.html"), "<!DOCTYPE html><body>#{MAIN}a</div>#{MAIN}b</div></body>")
            agent_pages.each { |name, text| File.write(File.join(output_dir, name), text) }
          end
          site.answer("/")
          failing = true
          File.write(File.join(tmp_path, "shard.yml"), "new")

          site.answer("/").body.should eq("<!DOCTYPE html><body>#{MAIN}\n#{alert("Error: stopped")}a</div>#{MAIN}b</div></body>")
          agent_pages.each { |name, text| site.answer("/#{name}").body.should eq("#{alert("Error: stopped")}\n#{text}") }
        end
      end

      it "keeps the last good site, all of it, when the next one stops half way or cannot be listed" do
        without_log do
          copied = CopiedSite.new
          site = copied.new_site(UnlistedSite)
          copied.set("src/b.cr", "b")
          site.answer("/")
          faults = {
            "half a site" => -> { copied.while_building = -> { copied.while_building = -> { }; raise IO::Error.new("half a site") }; nil },
            "no list"     => -> { site.fault = ->(_folder : String) { raise IO::Error.new("no list") }; nil },
            "css"         => -> { site.fault = ->(folder : String) { FileUtils.rm_r(folder) }; nil },
          }

          faults.each_with_index do |(message, arm), index|
            copied.set("README.md", "new #{index}")
            arm.call
            failed = site.answer("/b%20page.html").body
            failed.should match(/\A<div role="alert".*#{message}.*<\/div>\n<body>b<\/body>\z/m)
            site.answer("/logo.png").body.should eq("logo")
            site.answer("/css/style.css").status.should eq(HTTP::Status::OK)
            Dir.children(copied.folder).size.should eq(1)

            site.answer("/").should eq(copied.index(copied.present_files))
            Dir.children(copied.folder).size.should eq(1)
          end
        end
      end

      it "reports a missing entry while listing the finished site" do
        copied = CopiedSite.new
        site = copied.new_site(UnlistedSite)
        folder = File.join(copied.folder, "site0")
        css = File.join(folder, "css")
        other = File.join(folder, "more-css")
        copied.before_reading = -> { Dir.mkdir_p(other) }
        # Whichever folder is entered first, the other goes before its turn.
        message = ""
        site.fault = ->(path : String) do
          gone = path == css ? other : css
          FileUtils.rm_r(gone)
          error = expect_raises(File::NotFoundError) { File.info(gone) }
          message = HTML.escape(error.message || "")
        end

        without_log { site.answer("/") }.should eq(error_alone(message))
      end

      it "builds for what the command line makes part of the site, and for nothing else" do
        copied = CopiedSite.new
        names = [".claude/agents/a.md", "docs/old.html", "extra/pre.cr", "lib/a/src/a.cr"]
        names.each { |name| copied.set(name, "old") }
        arguments = ["-D", "docs", "--prelude", "./extra/pre"]

        {arguments => ["extra/pre.cr"], arguments + ["--skip-agent-files"] => ["extra/pre.cr"], [] of String => [] of String}.each do |given, more|
          site = copied.new_site(Docs::ServedSite, given)
          site.answer("/")
          expected = given.includes?("--skip-agent-files") ? more : [".claude/agents/a.md"] + more
          built = names.select do |name|
            builds = copied.builds
            copied.set(name, "new #{builds} #{name}")
            site.answer("/")
            copied.builds > builds
          end
          built.should eq(expected)
          site.close
        end
      end

      {% unless flag?(:win32) %}
        it "names a site that cannot be removed once, and tries it again before the next build" do
          copied = CopiedSite.new
          copied.site.answer("/")
          old = File.join(copied.folder, "site0", "css")
          File.chmod(old, 0o500)

          ::Log.capture("shards") do |logs|
            copied.set("README.md", "new")
            copied.site.answer("/").should eq(copied.index(copied.present_files))
            logs.check(:warn, /\A#{Regex.escape(File.dirname(old))} could not be removed \(.*Permission denied\)\. It is tried again before the next build\.\z/)
            Dir.children(copied.folder).sort!.should eq(["site0", "site1"])

            copied.set("README.md", "newer")
            copied.site.answer("/css/style.css").status.should eq(HTTP::Status::OK)
            copied.site.answer("/")
            Dir.children(copied.folder).sort!.should eq(["site0", "site2"])

            File.chmod(old, 0o700)
            copied.set("README.md", "newest")
            copied.site.answer("/")
            Dir.children(copied.folder).should eq(["site3"])
            logs.empty
          end
        ensure
          File.chmod(old, 0o700) if old && Dir.exists?(old)
        end
      {% end %}

      it "leaves a reused folder alone after a successful retry" do
        copied = CopiedSite.new
        site = copied.new_site(BusySite)
        site.answer("/")
        copied.set("README.md", "second")
        old = File.join(copied.folder, "site0")
        ::Log.capture("shards") do |logs|
          site.answer("/")
          logs.next(:warn, "#{old} could not be removed (In use). It is tried again before the next build.")
          logs.empty
        end
        Dir.children(copied.folder).sort!.should eq(["site0", "site1"])

        copied.set("README.md", "third")
        site.answer("/")
        Dir.children(copied.folder).should eq(["site2"])

        Dir.mkdir(old)
        copied.set("README.md", "fourth")
        site.answer("/")
        Dir.children(copied.folder).sort!.should eq(["site0", "site3"])
      end

      it "keeps nothing of a build that failed" do
        without_log do
          failing = true
          folder = File.join(tmp_path, "served")
          site = Docs::ServedSite.new(tmp_path, [] of String, folder) do |output_dir|
            Dir.mkdir_p(output_dir)
            File.write(File.join(output_dir, failing ? "half.html" : "index.html"), "<body>")
            raise Shards::Error.new("Error: stopped") if failing
          end
          site.answer("/").status.should eq(HTTP::Status::INTERNAL_SERVER_ERROR)

          failing = false
          site.answer("/").status.should eq(HTTP::Status::OK)
          site.answer("/half.html").status.should eq(HTTP::Status::NOT_FOUND)
        end
      end

      it "shows at the next refresh what was saved during a build" do
        copied = CopiedSite.new
        copied.set("README.md", "before")
        copied.while_building = -> { copied.set("README.md", "saved"); copied.while_building = -> { } }

        copied.site.answer("/").body.should eq(copied.page([{"README.md", "before"}]))
        copied.site.answer("/").body.should eq(copied.page([{"README.md", "saved"}]))
        copied.builds.should eq(2)
      end

      it "builds again when a file added during the build is gone by the next refresh" do
        copied = CopiedSite.new
        copied.before_reading = -> { copied.set(".mcp.json", "{}"); copied.before_reading = -> { } }
        copied.site.answer("/").should eq(copied.index([{".mcp.json", "{}"}]))

        copied.set(".mcp.json", nil)
        copied.site.answer("/").should eq(copied.index([] of {String, String}))
        copied.builds.should eq(2)
      end

      it "notices at its next change what was put back during a build with its old modification time" do
        {"README.md" => "before", ".mcp.json" => nil}.each do |name, before|
          copied = CopiedSite.new
          file = File.join(copied.project, name)
          time = Time.utc(2026, 1, 1)
          put_back = -> { copied.set(name, before); File.touch(file, time) if before }
          copied.set("src/a.cr", "a")
          put_back.call
          copied.before_reading = -> { copied.set(name, "between"); copied.before_reading = -> { } }
          copied.while_building = -> { put_back.call; copied.while_building = -> { } }

          2.times { copied.site.answer("/").should eq(copied.index([{"src/a.cr", "a"}, {name, "between"}])) }
          copied.set(name, "after")
          copied.site.answer("/").should eq(copied.index([{"src/a.cr", "a"}, {name, "after"}]))
          copied.site.close
          copied.set(name, nil)
        end
      end

      it "builds again after a save that was undone during a build" do
        copied = CopiedSite.new
        copied.set("README.md", "before")
        copied.before_reading = -> { sleep 20.milliseconds; copied.set("README.md", "between"); copied.before_reading = -> { } }
        copied.while_building = -> { copied.set("README.md", "before"); copied.while_building = -> { } }

        copied.site.answer("/").body.should eq(copied.page([{"README.md", "between"}]))
        copied.site.answer("/").body.should eq(copied.page([{"README.md", "before"}]))
        copied.site.answer("/")
        copied.builds.should eq(2)
      end

      it "gives the requests that waited for a failed build its error, and builds again for a later one" do
        without_log do
          copied = CopiedSite.new
          copied.set("src/a.cr", "broken")
          copied.while_building = -> { sleep 20.milliseconds }
          answers = Channel(String).new

          3.times { spawn { answers.send(copied.site.answer("/").body) } }
          Array.new(3) { answers.receive }.each(&.should(contain(ERROR)))
          copied.builds.should eq(1)

          copied.site.answer("/")
          copied.builds.should eq(2)
        end
      end

      it "builds again for a request that waited when the repair came during the failed build" do
        without_log do
          copied = CopiedSite.new
          copied.set("src/a.cr", "broken")
          copied.while_building = -> { sleep 20.milliseconds; copied.set("src/a.cr", "repaired"); copied.while_building = -> { } }
          answers = Channel(String).new

          2.times { spawn { answers.send(copied.site.answer("/").body) } }
          answers.receive.should contain(ERROR)
          answers.receive.should eq(copied.page([{"src/a.cr", "repaired"}]))
        end
      end

      it "lets requests wait for the build that is running" do
        copied = CopiedSite.new
        copied.set("README.md", "garage")
        copied.site.answer("/")
        copied.set("README.md", "new")
        copied.while_building = -> { Fiber.yield; sleep 10.milliseconds }
        answers = Channel(String).new

        4.times { spawn { answers.send(copied.site.answer("/").body) } }

        Array.new(4) { answers.receive }.uniq!.should eq([copied.page([{"README.md", "new"}])])
        copied.builds.should eq(2)
      end

      # Every combination of six inputs, each absent or with one of two texts,
      # and one of them also with a text that does not compile. The walk visits
      # all combinations in two orders: one change at a time for the most part,
      # then several inputs at once.
      it "matches a fresh site in every state of the project" do
        without_log do
          texts = CopiedSite::FILES.map_with_index { |_, index| index.zero? ? [nil, "x", "y", "broken"] : [nil, "x", "y"] }
          states = Indexable.cartesian_product(texts)
          states.size.should eq(972)

          copied = CopiedSite.new
          last_good = nil
          visits = 0_u32
          started = Time.utc
          {1, 365}.each do |stride|
            states.each_index do |index|
              state = CopiedSite::FILES.zip(states[index * stride % states.size])
              state.each { |name, text| copied.set(name, text) }
              files = state.compact_map { |name, text| {name, text} if text }
              broken = files.any? { |_, text| text == "broken" }
              last_good = files unless broken
              error = ERROR if broken

              copied.site.answer("/").should eq(copied.index(last_good, error))
              copied.read_files.should eq(files)
              visits += 1
              copied.site.answer("/logo.png").status.should eq(last_good ? HTTP::Status::OK : HTTP::Status::NOT_FOUND)

              builds = copied.builds
              copied.site.answer("/").should eq(copied.index(last_good, error))
              copied.site.answer("/b%20page.html").should eq(copied.second_page(last_good, error))
              (copied.builds - builds).should eq(broken ? 2 : 0)
            end
          end
          visits.should eq(1944)
          STDERR.puts "docs refresh walk: #{states.size} states, #{visits} visits, 0 full builds, #{(Time.utc - started).total_seconds.round(2)} s"
        end
      end

      # The rule in plain words: a page is served without a warning only when
      # it came from a build of the files as they are now. Each row of three
      # moves is made on one project, and the page is opened after each move.
      it "keeps the rule through every row of three moves" do
        without_log do
          copied = CopiedSite.new
          site = copied.new_site(UnlistedSite)
          copied.set("src/a.cr", "fine")
          site.answer("/").should eq(copied.index(copied.read_files))
          last_good = copied.read_files
          step = 0_u32
          passing = ->(name : String) do
            file = File.join(copied.project, name)
            before = File.read(file) if File.exists?(file)
            copied.before_reading = -> { sleep 20.milliseconds; copied.set(name, "passing"); copied.before_reading = -> { } }
            copied.while_building = -> { copied.set(name, before); copied.while_building = -> { } }
          end
          change = -> { copied.set("README.md", "text #{step}") }
          toggle = ->(path : String, make : Proc(String, Nil)) do
            File.symlink?(path) ? File.delete(path) : Dir.exists?(path) ? Dir.delete(path) : make.call(path)
          end
          moves = {
            "nothing"                                => -> { },
            "a text is changed"                      => change,
            "the code is broken or repaired"         => -> { copied.set("src/a.cr", File.read(File.join(copied.project, "src/a.cr")) == "fine" ? "broken" : "fine") },
            "a save is undone during a build"        => -> { change.call; passing.call("README.md") },
            "a source comes and goes during a build" => -> { change.call; passing.call("src/b.cr") },
            "the build stops half way"               => -> { change.call; copied.while_building = -> { copied.while_building = -> { }; raise IO::Error.new("half") } },
            "the list of files cannot be read"       => -> { change.call; site.fault = ->(_folder : String) { raise IO::Error.new("no list") } },
            "an empty folder is added or removed"    => -> { toggle.call(File.join(copied.project, "src/empty"), ->(path : String) { Dir.mkdir(path) }) },
          } of String => Proc(Nil)
          {% unless flag?(:win32) %}
            moves["a link is added or removed"] = -> { toggle.call(File.join(copied.project, "src/alias"), ->(path : String) { File.symlink("a.cr", path) }) }
          {% end %}

          started = Time.utc
          row = rows_of_three(moves.size.to_u8)
          row.each do |number|
            step += 1
            name = moves.keys[number]
            moves[name].call
            broken = File.read(File.join(copied.project, "src/a.cr")) == "broken"
            first_error = broken ? ERROR : nil
            first_error = "half" if name == "the build stops half way" # before the code is read
            first_error ||= "no list" if name == "the list of files cannot be read"

            {first_error, broken ? ERROR : nil}.each_with_index do |error, index|
              builds = copied.builds
              answer = site.answer("/")
              site.fault = nil # a broken build is not listed
              # An answer without a warning shows what its build read. That is
              # the present project, except when it changed meanwhile. Code
              # that is broken and repaired within one tick of the Windows
              # clock is as it was: the last good site is right without a build.
              last_good = copied.read_files unless error || copied.builds == builds
              fail "after #{name}: #{answer}" unless answer == copied.index(last_good, error)
              next if error || (index.zero? && name.ends_with?("during a build"))
              fail "after #{name}: #{last_good} is not the project" unless last_good == copied.present_files
            end

            builds = copied.builds
            site.answer("/").should eq(copied.index(last_good, broken ? ERROR : nil))
            (copied.builds - builds).should eq(broken ? 1 : 0)
          end
          row.size.should eq(moves.size ** 3 + 2)
          STDERR.puts "docs refresh moves: #{moves.size ** 3} rows of three moves, #{copied.builds} stand-in builds, 0 full builds, #{(Time.utc - started).total_seconds.round(2)} s"
        end
      end
    end

    describe "#close" do
      it "closes quietly when the site folder is already gone" do
        copied = CopiedSite.new
        copied.site.answer("/")
        copied.site.close
        Dir.exists?(copied.folder).should be_false

        ::Log.capture("shards") do |logs|
          copied.site.close
          logs.empty
        end
      end

      it "removes the site" do
        copied = CopiedSite.new
        copied.site.answer("/")
        Dir.exists?(copied.folder).should be_true

        copied.site.close
        Dir.exists?(copied.folder).should be_false
      end

      {% unless flag?(:win32) %}
        it "names the folder when it cannot be removed" do
          copied = CopiedSite.new
          copied.site.answer("/")
          css = File.join(copied.folder, "site0", "css")
          File.chmod(css, 0o500)

          ::Log.capture("shards") do |logs|
            copied.site.close
            logs.check(:warn, /\A#{Regex.escape(copied.folder)} could not be removed \(.*Permission denied\)\. Remove it by hand\.\z/)
          end
          File.chmod(css, 0o700)
          copied.site.close
          Dir.exists?(copied.folder).should be_false
        ensure
          File.chmod(css, 0o700) if css && Dir.exists?(css)
        end
      {% end %}

      it "waits for the build that is running" do
        copied = CopiedSite.new
        copied.while_building = -> { sleep 20.milliseconds }
        done = Channel(Nil).new
        spawn { copied.site.answer("/"); done.send(nil) }
        Fiber.yield

        copied.site.close
        done.receive
        Dir.exists?(copied.folder).should be_false
      end
    end
  end
end
