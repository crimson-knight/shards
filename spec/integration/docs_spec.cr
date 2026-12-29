require "./spec_helper"
require "http/client"
require "socket"
require "../../src/commands/docs"

private README = <<-MARKDOWN
  # Garage

  Opens at 8.
  MARKDOWN

private def write(name : String, text : String) : Nil
  Dir.mkdir_p(File.dirname(name))
  File.write(name, text)
end

private def write_garage : Nil
  write "shard.yml", "name: garage\nversion: 0.1.0\n"
  write "README.md", README
  write "src/garage.cr", "# The garage.\nmodule Garage\n  # Small ones.\n  CARS = 4\n  # Large ones.\n  TRUCKS = 2\n\n  # Opens the doors.\n  def self.open(day : Int32) : Bool\n    true\n  end\nend\n"
end

# Every file of a site, hidden ones too, with its content.
private def site_files(folder : String) : Hash(String, String)
  Dir.glob(Path[folder].to_posix.join("**", "*"), match: File::MatchOptions.glob_default | File::MatchOptions::DotFiles).select { |file| File.file?(file) }.to_h do |file|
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
  getter port : UInt16
  getter process : Process
  getter tmp : String

  def initialize(@tmp : String, arguments = [] of String, env = {} of String => String)
    Dir.mkdir_p(@tmp)
    @port = TCPServer.open("127.0.0.1", 0, &.local_address.port.to_u16)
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

  # How often the server started the compiler, failed builds too. It numbers
  # its folders by that, so this is right while the last build was a good one.
  def builds : UInt32
    File.basename(site).lchop("site").to_u32 + 1
  end

  def stop : Process::Status?
    return if @process.terminated?
    @process.terminate
    @process.wait
  end
end

describe "docs" do
  describe "a single run" do
    it "is the same when the command is called as a method" do
      Dir.cd(application_path) do
        write_garage
        write "docs-theme/style.css", ":root { --sidebar-bg: #0b1f33; }\n"
        write ".claude/CLAUDE.md", "# Garage\n"
        write ".claude/agents/clerk.md", "# Clerk\n"
        run "shards docs --output built"
        Shards::Commands::Docs.run(Dir.current, ["--output", "called"], IO::Memory.new)

        called = site_files("called")
        called.keys.should contain("agent-files/claude/CLAUDE.md")
        called.should eq(site_files("built"))
      end
    end

    # On Windows a single run copies no folder of agent files before #97.
    {% unless flag?(:win32) %}
      it "publishes each agent under agent-files/claude/agents" do
        Dir.cd(application_path) do
          write_garage
          write ".claude/agents/clerk.md", "# Clerk\n"
          Shards::Commands::Docs.run(Dir.current, [] of String, IO::Memory.new)

          site_files("docs")["agent-files/claude/agents/clerk.md"]?.should eq("# Clerk\n")
        end
      end
    {% end %}

    it "knows every option of the compiler that takes a value" do
      help = run("#{ENV.fetch("CRYSTAL", "crystal")} docs --help")
      options = help.scan(/[ ,](--?[a-zA-Z][\w-]*)[= ](?:[A-Z]|<|all\|)/).map(&.[1])

      options.should contain("--define")
      options.should contain("--exclude-warnings")
      (options - Shards::Commands::Docs::Options::VALUE_OPTIONS.to_a).should be_empty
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
            "two constants swapped" => -> { write "src/garage.cr", garage.sub(/(  # Small.*\n.*\n)(  # Large.*\n.*\n)/, "\\2\\1") },
            "a comment"             => -> { write "src/garage.cr", garage.sub("Opens the doors", "Opens both doors") },
            "code"                  => -> { write "src/garage.cr", garage.sub("day : Int32", "day : String") },
            "a source file added"   => -> { write "src/lift.cr", "# Lifts a car.\nclass Lift\nend\n" },
            "a source file renamed" => -> { File.rename("src/lift.cr", "src/ramp.cr") },
            "a source file moved"   => -> { Dir.mkdir("src/yard"); File.rename("src/ramp.cr", "src/yard/ramp.cr") },
            "a source file removed" => -> { File.delete("src/yard/ramp.cr") },
            "the README"            => -> { write "README.md", README.sub("8", "9") },
            "the README removed"    => -> { File.delete("README.md") },
            "shard.yml"             => -> { write "shard.yml", "name: workshop\nversion: 0.2.0\n" },
            "shard.lock"            => -> { write "shard.lock", "version: 2.0\nshards: {}\n" },
            "an agent file added"   => -> { write ".claude/agents/clerk.md", "# Clerk\n" },
            "an agent file removed" => -> { File.delete(".claude/agents/clerk.md") },
            "a theme added"         => -> { write "docs-theme/style.css", ":root { --sidebar-bg: red; }" },
            "a theme changed"       => -> { write "docs-theme/style.css", ":root { --sidebar-bg: blue; }" },
            "a theme removed"       => -> { File.delete("docs-theme/style.css") },
            "five paths at once"    => -> { write_garage; write "docs-theme/style.css", "a {}"; write "src/lift.cr", "class Lift\nend\n" },
          }
          fresh_builds = 0_u32
          compare = ->(name : String) do
            preview.get("/").status_code.should eq(200)
            run "shards docs --output fresh#{fresh_builds}"
            fresh = site_files("fresh#{fresh_builds}")
            fresh_builds += 1
            served = site_files(preview.site)
            differing = (fresh.keys | served.keys).reject { |path| fresh[path]? == served[path]? }
            fail "after #{name}: #{differing}" unless differing.empty?
            fresh
          end

          # The control: without a change nothing is built, and one file more
          # in the served site is seen.
          seen = compare.call("nothing").keys.to_set
          preview.builds.should eq(1)
          File.write(File.join(preview.site, ".stale.md"), "")
          expect_raises(Spec::AssertionFailed, %(after a hidden file: [".stale.md"])) { compare.call("a hidden file") }
          File.delete(File.join(preview.site, ".stale.md"))

          changes.each do |name, change|
            builds = preview.builds
            change.call
            fresh = compare.call(name)
            preview.builds.should eq(builds + 1)

            seen.concat(fresh.keys)
            seen.each do |path|
              response = preview.get("/#{path}")
              answer = response.status_code == 200 ? without_times(response.body) : response.status_code
              fail "after #{name}: /#{path}" unless answer == fresh.fetch(path, 404)
            end
          end
          seen.should contain("Lift.html")

          write "src/lift.cr", "class Lift\n  def up(\nend\n"
          broken = preview.get("/Lift.html")
          broken.status_code.should eq(200)
          broken.body.should match(/<div class="main-content">\s*<div role="alert"/)
          broken.body.should contain("In #{Path["src", "lift.cr"]}:3:1")
          File.delete("src/lift.cr")
          preview.get("/Lift.html").status_code.should eq(404)
          preview.get("/").body.should_not contain(%(role="alert"))
          preview.builds.should eq(changes.size + 3) # the first, one for each change, the failed one and the repair
          STDERR.puts "docs --serve against fresh builds: 1 control, #{changes.size} changes, the last one of five paths, " \
                      "#{preview.builds} builds by the server (1 failed), #{fresh_builds} fresh ones, #{(Time.utc - started).total_seconds.round(1)} s"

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
          write "stalled", "#!/bin/sh\ntrap '' TERM\necho $$ > #{File.expand_path("pid")}\nwhile :; do sleep 0.05; done\n"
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

    it "refuses an output folder, another format and a missing value with exit status 1" do
      Dir.cd(application_path) do
        write_garage
        output = "--serve keeps its site in a temporary folder. Use --output without --serve."
        format = %(--serve needs --format=html, got "json")
        {
          ["--serve", "--output", "site"]  => output,
          ["-osite", "--serve"]            => output,
          ["--serve", "--output"]          => output,
          ["--output", "--serve"]          => %(--output needs a folder, got "--serve". For a folder with that name: --output=--serve),
          ["--serve", "-o", "--skip-llms"] => %(-o needs a folder, got "--skip-llms". For a folder with that name: --output=--skip-llms),
          ["--port", "--serve"]            => %(--port needs a number from 1 to 65535, got "--serve"),
          ["--serve", "--format=json"]     => format,
          ["-f", "json", "--serve"]        => format,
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
