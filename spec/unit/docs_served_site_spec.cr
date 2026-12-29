require "./spec_helper"
require "log/spec"
require "../../src/commands/docs"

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

  def site : Shards::Commands::Docs::ServedSite
    @site ||= new_site(Shards::Commands::Docs::ServedSite)
  end

  def new_site(kind : T.class, arguments = [] of String) : T forall T
    kind.new(@project, arguments, @folder) do |output_dir|
      @builds += 1
      @before_reading.call
      files = present_files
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
    %(<body><div class="main-content">#{files.join { |name, text| "[#{name}: #{text}]" }}</div></body>)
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

private ERROR = %(<pre style="margin: 12px 0 0; padding: 0; border: 0; background: none; color: inherit; overflow: auto">In src/a.cr:1:1\n\n 1 | &lt;broken&gt;\nError: undefined</pre>)

# A project whose files disappear after they were listed.
private class VanishingSite < Shards::Commands::Docs::ServedSite
  protected def digest(file : String) : String
    File.delete(file) if file.ends_with?("gone.cr")
    super
  end
end

# A site whose list of files cannot be read, once after each time it is told so.
private class UnlistedSite < Shards::Commands::Docs::ServedSite
  property? listing_fails = false

  protected def names_below(folder : String) : Set(String)
    if listing_fails?
      self.listing_fails = false
      raise IO::Error.new("no list")
    end
    super
  end
end

# Every sequence of three out of *count* moves, in one row without repetition.
private def rows_of_three(count : Int32) : Array(Int32)
  seen = Set({Int32, Int32, Int32}).new
  row = [0, 0]
  while move = (0...count).reverse_each.find { |candidate| seen.add?({row[-2], row[-1], candidate}) }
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

      it "includes every argument that names a path: whole, after = and without .cr" do
        copied = CopiedSite.new
        ["extra/named.cr", "extra/pre.cr", "extra/plain.cr", "docs/old.html", "extra/other.cr"].each { |name| copied.set(name, name) }
        arguments = ["--project-name=a", "extra/named.cr", "--prelude=./extra/pre.cr", "./extra/plain", "-D", "docs", "--empty=", "gone.cr"]

        copied.found(copied.new_site(Docs::ServedSite, arguments)).should eq(
          ["docs", "docs/old.html", "extra/named.cr", "extra/plain.cr", "extra/pre.cr"])

        copied.set("gone.cr", "back")
        copied.found(copied.new_site(Docs::ServedSite, ["gone"])).should contain("gone.cr")
      end

      it "looks only at the folder itself when an argument names the project or a folder above it" do
        copied = CopiedSite.new
        copied.set("notes.txt", "note")
        above = File.dirname(copied.project)

        ["--base-path=#{copied.project}", "--base-path=#{above}", "."].each do |argument|
          named = argument == "--base-path=#{above}" ? above : copied.project
          state = copied.new_site(Docs::ServedSite, [argument]).present_state.reject { |_, entry| entry == "missing" }
          state.keys.should eq([named])
        end
      end

      it "calls a file missing that is removed while the files are read" do
        copied = CopiedSite.new
        copied.set("src/a.cr", "a")
        copied.set("src/gone.cr", "gone")
        state = copied.new_site(VanishingSite).present_state

        state[File.join(copied.project, "src", "a.cr")].should start_with("file ")
        state[File.join(copied.project, "src", "gone.cr")].should eq("File::NotFoundError")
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
        copied.site.answer("/css/style.css").should eq(Docs::ServedSite::Answer.new(:ok, "text/css; charset=utf-8", "a {}"))
        copied.site.answer("/logo.png").should eq(Docs::ServedSite::Answer.new(:ok, "application/octet-stream", "logo"))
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
        copied.site.answer("/b%20page.html").should eq(Docs::ServedSite::Answer.new(:ok, "text/html; charset=utf-8", "<body>b</body>"))

        copied.set("src/a.cr", "broken")
        without_log { copied.site.answer("/b%20page.html") }.body.should match(/\A<body>\n<div role="alert".*<\/div>b<\/body>\z/m)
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
            Docs::ServedSite::Answer.new(:not_found, "text/plain; charset=utf-8", "This path is not in the documentation.\n"))
        end
      end

      it "shows the compile error above the last site until the repair" do
        without_log do
          copied = CopiedSite.new
          copied.set("src/a.cr", "good")
          good = copied.site.answer("/")
          copied.set("src/a.cr", "broken")

          failed = copied.site.answer("/")
          failed.status.should eq(HTTP::Status::OK)
          failed.body.should start_with(%(<body><div class="main-content">\n<div role="alert"))
          failed.body.should contain(ERROR)
          failed.body.should_not contain("A note.")
          failed.body.should end_with("[src/a.cr: good]</div></body>")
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
            answer = copied.site.answer("/")
            answer.status.should eq(HTTP::Status::INTERNAL_SERVER_ERROR)
            answer.content_type.should eq("text/html; charset=utf-8")
            answer.body.should contain(ERROR)
          end
          copied.builds.should eq(2)
          copied.site.answer("/css/style.css").status.should eq(HTTP::Status::NOT_FOUND)
        end
      end

      it "reports a build that wrote no index page, and an error of the file system, in the terminal too" do
        {
          "crystal docs wrote no index.html" => ->(folder : String) { Dir.mkdir_p(folder); nil },
          "disk full"                        => ->(_folder : String) { raise IO::Error.new("disk full"); nil },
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

      it "shows the error in a page of its own: after its body tag, or first when it has none" do
        without_log do
          pages = {
            "body.html"     => {"<BODY class=\"a\"><h1>Demo</h1>", "<BODY class=\"a\">\n<div role=\"alert\"", "</div><h1>Demo</h1>"},
            "fragment.html" => {"<h1>Demo</h1>", "\n<div role=\"alert\"", "</div><h1>Demo</h1>"},
            "tbody.html"    => {"<bodywork>Demo", "\n<div role=\"alert\"", "</div><bodywork>Demo"},
          }
          failing = false
          site = Docs::ServedSite.new(tmp_path, ["shard.yml"], File.join(tmp_path, "served")) do |output_dir|
            raise Shards::Error.new("Error: stopped") if failing
            Dir.mkdir_p(output_dir)
            File.write(File.join(output_dir, "index.html"), "")
            pages.each { |name, (text, _, _)| File.write(File.join(output_dir, name), text) }
          end
          site.answer("/")
          failing = true
          File.write(File.join(tmp_path, "shard.yml"), "new")

          pages.each do |name, (_, first, last)|
            body = site.answer("/#{name}").body
            body.should start_with(first)
            body.should end_with(last)
            body.should contain(">Error: stopped</pre>")
          end
        end
      end

      it "keeps the last good site, all of it, when the next one stops half way or cannot be listed" do
        without_log do
          copied = CopiedSite.new
          site = copied.new_site(UnlistedSite)
          copied.set("src/b.cr", "b")
          good = site.answer("/").body
          faults = {
            "half a site" => -> { copied.while_building = -> { copied.while_building = -> { }; raise IO::Error.new("half a site") }; nil },
            "no list"     => -> { site.listing_fails = true; nil },
          }

          faults.each_with_index do |(message, arm), index|
            copied.set("README.md", "new #{index}")
            arm.call
            failed = site.answer("/b%20page.html").body
            failed.should contain(">#{message}</pre>")
            failed.should end_with("</div>b</body>")
            site.answer("/logo.png").body.should eq("logo")
            Dir.children(copied.folder).size.should eq(1)

            site.answer("/").body.should eq(copied.page)
            site.answer("/").body.should_not eq(good)
            Dir.children(copied.folder).size.should eq(1)
          end
        end
      end

      {% unless flag?(:win32) %}
        it "goes on with the new site when the old one cannot be removed" do
          copied = CopiedSite.new
          copied.site.answer("/")
          old = File.join(copied.folder, Dir.children(copied.folder).first, "css")
          File.chmod(old, 0o500)
          copied.set("README.md", "new")

          copied.site.answer("/").body.should eq(copied.page)
          copied.site.answer("/css/style.css").status.should eq(HTTP::Status::OK)
        ensure
          File.chmod(old, 0o700) if old
        end
      {% end %}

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
              fresh = copied.page(files)
              last_good = fresh unless broken

              answer = copied.site.answer("/")
              visits += 1
              copied.site.answer("/logo.png").status.should eq(last_good ? HTTP::Status::OK : HTTP::Status::NOT_FOUND)
              if broken && last_good
                answer.body.should contain(ERROR)
                answer.body.should end_with(last_good.lchop(%(<body><div class="main-content">)))
              else
                answer.body.should eq(fresh)
                builds = copied.builds
                copied.site.answer("/").body.should eq(fresh)
                copied.builds.should eq(builds)
                second_page = files.any? { |name, _| name == "src/b.cr" }
                copied.site.answer("/b%20page.html").status.should eq(second_page ? HTTP::Status::OK : HTTP::Status::NOT_FOUND)
              end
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
          last_good = site.answer("/").body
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
            "nothing"                                     => -> { },
            "a text is changed"                           => change,
            "the code is broken or repaired"              => -> { copied.set("src/a.cr", File.read(File.join(copied.project, "src/a.cr")) == "fine" ? "broken" : "fine") },
            "a save is undone during a build"             => -> { change.call; passing.call("README.md") },
            "a source comes and goes during a build"      => -> { change.call; passing.call("src/b.cr") },
            "an agent file comes and goes during a build" => -> { change.call; passing.call(".mcp.json") },
            "the build stops half way"                    => -> { change.call; copied.while_building = -> { copied.while_building = -> { }; raise IO::Error.new("half") } },
            "the list of files cannot be read"            => -> { change.call; site.listing_fails = true },
            "an empty folder is added or removed"         => -> { toggle.call(File.join(copied.project, "src/empty"), ->(path : String) { Dir.mkdir(path) }) },
          } of String => Proc(Nil)
          {% unless flag?(:win32) %}
            moves["a link is added or removed"] = -> { toggle.call(File.join(copied.project, "src/alias"), ->(path : String) { File.symlink("a.cr", path) }) }
          {% end %}

          started = Time.utc
          row = rows_of_three(moves.size)
          row.each do |number|
            step += 1
            name = moves.keys[number]
            moves[name].call
            broken = File.read(File.join(copied.project, "src/a.cr")) == "broken"
            opened = {site.answer("/").body, site.answer("/").body}
            site.listing_fails = false # a broken build is not listed

            fails_once = name.in?("the build stops half way", "the list of files cannot be read")
            opened.each_with_index do |body, index|
              if broken || (fails_once && index == 0)
                fail "after #{name}: no warning" unless body.includes?(%(role="alert"))
                fail "after #{name}: another page than the last good one" unless body.ends_with?(last_good.lchop(%(<body><div class="main-content">)))
              elsif index == 1 || !name.ends_with?("during a build")
                fail "after #{name}: #{body} is not #{copied.page}" unless body == copied.page
              end
              last_good = body unless body.includes?(%(role="alert"))
            end

            builds = copied.builds
            site.answer("/")
            (copied.builds - builds).should eq(broken ? 1 : 0)
          end
          row.size.should eq(moves.size ** 3 + 2)
          STDERR.puts "docs refresh moves: #{moves.size ** 3} rows of three moves, #{copied.builds} stand-in builds, 0 full builds, #{(Time.utc - started).total_seconds.round(2)} s"
        end
      end
    end

    describe "#close" do
      it "removes the site" do
        copied = CopiedSite.new
        copied.site.answer("/")
        Dir.exists?(copied.folder).should be_true

        copied.site.close
        Dir.exists?(copied.folder).should be_false
      end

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
