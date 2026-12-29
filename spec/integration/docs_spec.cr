require "./spec_helper"
require "http/client"
require "socket"
require "../../src/commands/docs"

private CRYSTAL_BIN = ENV.fetch("CRYSTAL", "crystal")

private README = <<-MARKDOWN
  # Garage

  | Method | Price |
  |:-------|------:|
  | `open \\| close` | 12 |
  MARKDOWN

private def write(name : String, text : String) : Nil
  Dir.mkdir_p(File.dirname(name))
  File.write(name, text)
end

private def write_garage : Nil
  write "shard.yml", "name: garage\nversion: 0.1.0\n"
  write "README.md", README
  write "src/garage.cr", "# The garage.\nmodule Garage\n  # Opens the doors.\n  def self.open(day : Int32) : Bool\n    true\n  end\nend\n"
end

# The variables of one `:root` block, by name.
private def variables(block : String) : Hash(String, String)
  block.scan(/(--[\w-]+):\s*([^;]+);/).to_h { |match| {match[1], match[2]} }
end

private def site_files(folder : String) : Hash(String, String)
  Dir.glob(Path[folder].to_posix.join("**", "*")).select { |file| File.file?(file) }.to_h do |file|
    {Path[file].relative_to(folder).to_posix.to_s, without_times(File.read(file))}
  end
end

private def without_times(text : String) : String
  text.gsub(/"generated_at":"[^"]*"/, "")
end

# The server of the project in the present folder, with *tmp* for its
# temporary files. The address is known when the block starts.
private class Preview
  getter output = IO::Memory.new
  getter port : Int32
  getter process : Process
  getter tmp : String

  def initialize(@tmp : String, arguments = [] of String, env = {} of String => String)
    Dir.mkdir_p(@tmp)
    @port = TCPServer.open("127.0.0.1", 0, &.local_address.port)
    folders = {"TMPDIR" => @tmp, "TMP" => @tmp, "TEMP" => @tmp, "CRYSTAL_PATH" => Shards::Specs.crystal_path}
    @process = Process.new("shards", ["docs", "--serve", "--port", @port.to_s] + arguments,
      env: folders.merge(env), output: @output, error: @output)
  end

  def self.open(tmp : String, arguments = [] of String, & : Preview ->) : Nil
    preview = new(tmp, arguments)
    begin
      600.times do
        break if preview.output.to_s.includes?("Documentation: ")
        sleep 100.milliseconds
      end
      preview.output.to_s.should contain("Documentation: http://127.0.0.1:#{preview.port}/ (Ctrl+C stops it)")
      yield preview
    ensure
      preview.stop
    end
  end

  def get(path : String) : HTTP::Client::Response
    HTTP::Client.get("http://127.0.0.1:#{@port}#{path}")
  end

  # The folder of the finished site, the only one there is.
  def site : String
    found = Dir.glob(Path[@tmp].to_posix.join("minecart-docs*", "site*"))
    found.size.should eq(1)
    found.first
  end

  def stop : Process::Status?
    return if @process.terminated?
    @process.terminate
    @process.wait
  end
end

describe "docs" do
  describe "the generated site" do
    it "has only the project's own text on the index page, with its table" do
      Dir.cd(application_path) do
        write_garage
        run "shards docs"

        index = File.read("docs/index.html")
        index.should_not contain("minecart")
        index.should_not contain("Minecart")
        index.should contain(%(<thead>\n<tr><th style="text-align: left">Method</th><th style="text-align: right">Price</th></tr>))
        index.should contain(%(<td style="text-align: left"><code>open | close</code></td><td style="text-align: right">12</td>))
        index.should_not contain("|:---")

        # The Markdown copy keeps the table as Markdown.
        File.read("docs/index.md").should contain("|:-------|------:|")
      end
    end

    it "has the buttons, exports and Markdown copy on every page, and no story about a tool" do
      Dir.cd(application_path) do
        write_garage
        write "src/garage.cr", "# The shards of the garage.\nmodule Shards\nend\n\n# Rings the bell.\ndef ring : Nil\nend\n"
        run "shards docs"

        {"index", "Shards", "toplevel"}.each do |name|
          page = File.read("docs/#{name}.html")
          page.should_not contain("ashard-story")
          page.should_not contain("minecart-story")
          page.should_not match(/minecart/i)
          page.should contain("window.__openInClaude()")
          page.should contain("window.__openInChatGPT()")
          page.should contain("window.__openInGemini()")
          page.should contain(%(<a class="ai-btn resource-btn" href="index.json">JSON</a>))
          page.should contain(%(<a class="ai-btn resource-btn" href="llms.txt">llms.txt</a>))
          File.read("docs/#{name}.md").should_not be_empty
        end
        File.read("docs/Shards.md").should contain("The shards of the garage.")
        File.read("docs/toplevel.md").should contain("Rings the bell.")
      end
    end

    it "uses every theme variable, and looks like Crystal's own site without a theme" do
      Dir.cd(application_path) do
        write_garage
        run "#{CRYSTAL_BIN} docs --output plain"
        plain = File.read("plain/css/style.css")
        themed = Shards::Commands::Docs.use_theme_variables(plain)
        light, dark = Shards::Commands::Docs::CSS_VARIABLES.split("@media").map { |block| variables(block) }

        used = (themed + Shards::Commands::Docs::AI_BUTTONS_CSS).scan(/var\((--[\w-]+)/).map(&.[1]).to_set
        used.should eq(light.keys.to_set)

        # With the default values put back, only the border is missing that
        # code blocks and tables share in dark mode.
        shared_border = "    border: 1px solid #353535;\n  }\n\n  table th"
        light_css, dark_css = themed.split("@media (prefers-color-scheme: dark)")
        light_css = light_css.gsub(/var\((--[\w-]+)\)/) { light[$1] }
        dark_css = dark_css.gsub(/var\((--[\w-]+)\)/) { dark[$1] }
        dark_css = dark_css.sub("    ;\n  }\n\n  table th", shared_border)
        "#{light_css}@media (prefers-color-scheme: dark)#{dark_css}".downcase.should eq(plain.downcase)
      end
    end

    it "puts the project's own stylesheet last" do
      Dir.cd(application_path) do
        write_garage
        write "docs-theme/style.css", ":root { --sidebar-bg: #0b1f33; }\n.sidebar { background-image: none; }\n"
        run "shards docs"

        css = File.read("docs/css/style.css")
        css.should contain("background-color: var(--sidebar-bg);")
        css.should end_with(File.read("docs-theme/style.css"))
      end
    end

    it "is the same when the command is called as a method" do
      Dir.cd(application_path) do
        write_garage
        write "docs-theme/style.css", ":root { --sidebar-bg: #0b1f33; }\n"
        write ".claude/agents/clerk.md", "# Clerk\n"
        run "shards docs --output built"
        Shards::Commands::Docs.run(Dir.current, ["--output", "called"])

        called = site_files("called")
        called.keys.should contain("agent-files/claude/agents/clerk.md")
        called.should eq(site_files("built"))
      end
    end

    it "prints its own help without building" do
      Dir.cd(application_path) do
        {"shards docs --help", "shards docs -h", "shards docs --serve --help"}.each do |command|
          run(command).should eq(Shards::Commands::Docs::HELP + "\n")
        end
        Dir.exists?("docs").should be_false
      end
    end
  end

  describe "--serve" do
    it "has after each kind of change exactly the files of a fresh build" do
      Dir.cd(application_path) do
        write_garage
        started = Time.utc
        Preview.open(File.expand_path("tmp")) do |preview|
          garage = File.read("src/garage.cr")
          changes = {
            "nothing"               => -> { },
            "a comment"             => -> { write "src/garage.cr", garage.sub("Opens the doors", "Opens both doors") },
            "code"                  => -> { write "src/garage.cr", garage.sub("day : Int32", "day : String") },
            "a source file added"   => -> { write "src/lift.cr", "# Lifts a car.\nclass Lift\nend\n" },
            "a source file renamed" => -> { File.rename("src/lift.cr", "src/ramp.cr") },
            "a source file moved"   => -> { Dir.mkdir("src/yard"); File.rename("src/ramp.cr", "src/yard/ramp.cr") },
            "a source file removed" => -> { File.delete("src/yard/ramp.cr") },
            "the README"            => -> { write "README.md", README.sub("12", "13") },
            "the README removed"    => -> { File.delete("README.md") },
            "shard.yml"             => -> { write "shard.yml", "name: workshop\nversion: 0.2.0\n" },
            "shard.lock"            => -> { write "shard.lock", "version: 2.0\nshards: {}\n" },
            "an agent file added"   => -> { write ".claude/agents/clerk.md", "# Clerk\n" },
            "an agent file removed" => -> { File.delete(".claude/agents/clerk.md") },
            "a theme added"         => -> { write "docs-theme/style.css", ":root { --sidebar-bg: red; }" },
            "a theme changed"       => -> { write "docs-theme/style.css", ":root { --sidebar-bg: blue; }" },
            "a theme removed"       => -> { File.delete("docs-theme/style.css") },
            "three at once"         => -> { write_garage; write "docs-theme/style.css", "a {}"; write "src/lift.cr", "class Lift\nend\n" },
          }
          seen = Set(String).new
          changes.each_with_index do |(name, change), index|
            change.call
            preview.get("/").status_code.should eq(200)
            run "shards docs --output fresh#{index}"
            fresh = site_files("fresh#{index}")
            served = site_files(preview.site)
            served.keys.sort!.should eq(fresh.keys.sort!)
            fail "after #{name}: #{fresh.keys.reject { |path| fresh[path] == served[path] }}" unless fresh == served

            seen.concat(fresh.keys)
            seen.each do |path|
              response = preview.get("/#{path}")
              answer = response.status_code == 200 ? without_times(response.body) : response.status_code
              fail "after #{name}: /#{path}" unless answer == fresh.fetch(path, 404)
            end
          end
          {"Lift.html", "Lift.md", "agent-files/claude/agents/clerk.md"}.each { |path| seen.should contain(path) }

          same = preview.site
          preview.get("/").status_code.should eq(200)
          preview.site.should eq(same)

          write "src/lift.cr", "class Lift\n  def up(\nend\n"
          broken = preview.get("/Lift.html")
          broken.status_code.should eq(200)
          broken.body.should match(/<div class="main-content">\s*<div role="alert"/)
          broken.body.should contain("In #{Path["src", "lift.cr"]}:3:1")
          File.delete("src/lift.cr")
          preview.get("/Lift.html").status_code.should eq(404)
          preview.get("/").body.should_not contain(%(role="alert"))
          STDERR.puts "docs --serve against fresh builds: #{changes.size} changes, #{2 * changes.size + 1} full builds, #{(Time.utc - started).total_seconds.round(1)} s"

          {% unless flag?(:win32) %}
            preview.stop.try(&.exit_code).should eq(0)
            Dir.children(preview.tmp).should be_empty
          {% end %}
        end
      end
    end

    it "builds again when a file named on the command line changes" do
      Dir.cd(application_path) do
        write_garage
        write "extra/shop.cr", "# Sells tires.\nclass Shop\nend\n"
        Preview.open(File.expand_path("tmp"), ["extra/shop.cr"]) do |preview|
          preview.get("/Shop.html").body.should contain("Sells tires.")
          write "extra/shop.cr", "# Sells wheels.\nclass Shop\nend\n"
          preview.get("/Shop.html").body.should contain("Sells wheels.")
          run "shards docs --output fresh extra/shop.cr"
          site_files(preview.site).should eq(site_files("fresh"))
        end
      end
    end

    {% unless flag?(:win32) %}
      it "stops at once while the compiler hangs, and leaves nothing behind" do
        Dir.cd(application_path) do
          write_garage
          write "stalled", "#!/bin/sh\ntrap '' TERM\necho $$ > #{File.expand_path("pid")}\nsleep 60 & wait\nsleep 60\n"
          File.chmod("stalled", 0o755)
          preview = Preview.new(File.expand_path("tmp"), env: {"CRYSTAL" => File.expand_path("stalled")})
          begin
            100.times do
              break if File.exists?("pid") && File.read("pid").ends_with?('\n')
              sleep 100.milliseconds
            end
            compiler = File.read("pid").to_i64
            started = Time.utc
            preview.stop.try(&.exit_code).should eq(0)

            preview.output.to_s.should_not contain("Documentation: ")
            (Time.utc - started).should be < 20.seconds
            Process.exists?(compiler).should be_false
            Dir.children(preview.tmp).should be_empty
          ensure
            preview.stop
          end
        end
      end
    {% end %}

    it "refuses an output folder and another format with exit status 1" do
      Dir.cd(application_path) do
        write_garage
        output = "--serve keeps its site in a temporary folder. Use --output without --serve."
        format = %(--serve needs --format=html, got "json")
        {
          ["--serve", "--output", "site"] => output,
          ["-osite", "--serve"]           => output,
          ["--serve", "--output"]         => output,
          ["--serve", "--format=json"]    => format,
          ["-f", "json", "--serve"]       => format,
        }.each do |arguments, message|
          text = IO::Memory.new
          status = Process.run("shards", ["docs", "--no-color"] + arguments, output: text, error: text)
          status.exit_code.should eq(1)
          text.to_s.should contain(message)
        end
        Dir.exists?("site").should be_false
      end
    end

    it "names the port that is in use" do
      Dir.cd(application_path) do
        write_garage
        TCPServer.open("127.0.0.1", 0) do |other|
          port = other.local_address.port
          error = expect_raises(FailedCommand) { run "shards docs --serve --port #{port} --no-color" }

          error.stdout.should contain("Port #{port} on 127.0.0.1 cannot be used")
          error.stdout.should contain("Choose another one: minecart docs --serve --port N")
        end
      end
    end
  end
end
