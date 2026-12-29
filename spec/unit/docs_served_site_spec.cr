require "./spec_helper"
require "log/spec"
require "../../src/commands/docs"

# Stands in for `crystal docs`: its site is a plain copy of the project, so the
# right answer for each state of the project is known without a build.
private class CopiedSite
  FILES = ["src/a.cr", "src/b.cr", "README.md", "shard.yml", "docs-theme/style.css", ".claude/CLAUDE.md"]

  getter project : String = File.join(tmp_path, "project")
  getter folder : String = File.join(tmp_path, "served")
  getter builds = 0_u32
  property while_building : Proc(Nil) = -> { }

  def site : Shards::Commands::Docs::ServedSite
    @site ||= Shards::Commands::Docs::ServedSite.new(@project, [] of String, @folder) do |output_dir|
      @builds += 1
      files = FILES.compact_map do |name|
        file = File.join(@project, name)
        {name, File.read(file)} if File.exists?(file)
      end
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

  def page(files : Array({String, String})) : String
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

private def without_log(&)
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
      it "names the files of the site with the digest of their content" do
        copied = CopiedSite.new
        copied.set("README.md", "garage")
        copied.set("lib/other/src/other.cr", "other")
        copied.set("notes.txt", "note")

        copied.site.present_state.should eq({
          File.join(copied.project, "README.md") => Digest::SHA256.hexdigest("garage"),
        })
      end

      it "includes hidden files, the lock, agent files and files named on the command line" do
        copied = CopiedSite.new
        names = [
          "src/.hidden.cr", "src/deep/er/a.cr", "docs-theme/fonts/a.css", "shard.lock", ".mcp.json", ".claude/settings.json",
          ".claude/agents/a.md", ".claude/skills/a/SKILL.md", ".claude/commands/a.md", "extra/named.cr",
        ]
        names.each { |name| copied.set(name, name) }
        site = Docs::ServedSite.new(copied.project, ["--project-name=a", "extra/named.cr"], copied.folder) { }

        site.present_state.keys.sort!.should eq(names.map { |name| File.expand_path(name, copied.project) }.sort!)
      end

      it "leaves out a file that is removed while the files are read" do
        copied = CopiedSite.new
        copied.set("src/a.cr", "a")
        copied.set("src/gone.cr", "gone")
        site = VanishingSite.new(copied.project, [] of String, copied.folder) { }

        site.present_state.keys.should eq([File.join(copied.project, "src", "a.cr")])
      end

      {% unless flag?(:win32) %}
        it "follows a linked folder once" do
          copied = CopiedSite.new
          copied.set("shared/a.cr", "a")
          copied.set("src/main.cr", "main")
          File.symlink(File.join(copied.project, "shared"), File.join(copied.project, "src/shared"))
          File.symlink(File.join(copied.project, "src"), File.join(copied.project, "src/again"))

          copied.site.present_state.keys.sort!.should eq([
            File.join(copied.project, "src/main.cr"), File.join(copied.project, "src/shared/a.cr"),
          ])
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
          copied.set("src/a.cr", "repaired")
          copied.site.answer("/").body.should eq(copied.page([{"src/a.cr", "repaired"}]))
          copied.builds.should eq(builds)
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
              if broken && last_good
                answer.body.should contain(ERROR)
                answer.body.should end_with(last_good.lchop(%(<body><div class="main-content">)))
              else
                answer.body.should eq(fresh)
                builds = copied.builds
                copied.site.answer("/").body.should eq(fresh)
                copied.builds.should eq(builds)
              end
            end
          end
          visits.should eq(1944)
          STDERR.puts "docs refresh walk: #{states.size} states, #{visits} visits, 0 full builds, #{(Time.utc - started).total_seconds.round(2)} s"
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
