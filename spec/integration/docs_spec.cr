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
    it "shows after each kind of change what a fresh build shows" do
      Dir.cd(application_path) do
        write_garage
        port = TCPServer.open("127.0.0.1", 0, &.local_address.port)
        started = Time.utc
        output = IO::Memory.new
        server = Process.new("shards", ["docs", "--serve", "--port", port.to_s],
          env: {"CRYSTAL_PATH" => Shards::Specs.crystal_path}, output: output, error: output)

        begin
          client = HTTP::Client.new("127.0.0.1", port)
          200.times do
            break if output.to_s.includes?("Documentation: http://127.0.0.1:#{port}/")
            sleep 100.milliseconds
          end
          output.to_s.should contain("Documentation: http://127.0.0.1:#{port}/ (Ctrl+C stops it)")

          garage = File.read("src/garage.cr")
          changes = {
            "nothing"               => -> { },
            "a comment"             => -> { write "src/garage.cr", garage.sub("Opens the doors", "Opens both doors") },
            "code"                  => -> { write "src/garage.cr", garage.sub("day : Int32", "day : String") },
            "a source file added"   => -> { write "src/lift.cr", "# Lifts a car.\nclass Lift\nend\n" },
            "a source file renamed" => -> { File.rename("src/lift.cr", "src/ramp.cr") },
            "a source file removed" => -> { File.delete("src/ramp.cr") },
            "the README"            => -> { write "README.md", README.sub("12", "13") },
            "the README removed"    => -> { File.delete("README.md") },
            "shard.yml"             => -> { write "shard.yml", "name: workshop\nversion: 0.2.0\n" },
            "a theme added"         => -> { write "docs-theme/style.css", ":root { --sidebar-bg: red; }" },
            "a theme changed"       => -> { write "docs-theme/style.css", ":root { --sidebar-bg: blue; }" },
            "a theme removed"       => -> { File.delete("docs-theme/style.css") },
            "three at once"         => -> { write_garage; write "docs-theme/style.css", "a {}"; write "src/lift.cr", "class Lift\nend\n" },
          }
          changes.each_with_index do |(name, change), index|
            change.call
            client.get("/").status_code.should eq(200)
            run "shards docs --output fresh#{index}"
            fresh = site_files("fresh#{index}")
            served = fresh.keys.to_h { |path| {path, without_times(client.get("/#{path}").body)} }
            fail "after #{name}: #{fresh.keys.reject { |path| fresh[path] == served[path] }}" unless fresh == served
          end

          write "src/lift.cr", "class Lift\n  def up(\nend\n"
          broken = client.get("/Lift.html")
          broken.status_code.should eq(200)
          broken.body.should match(/<div class="main-content">\s*<div role="alert"/)
          broken.body.should contain("In #{Path["src", "lift.cr"]}:3:1")
          File.delete("src/lift.cr")
          client.get("/Lift.html").status_code.should eq(404)
          client.get("/").body.should_not contain(%(role="alert"))
          STDERR.puts "docs --serve against fresh builds: #{changes.size} changes, #{(Time.utc - started).total_seconds.round(1)} s"

          {% unless flag?(:win32) %}
            folders = Dir.glob(File.join(Dir.tempdir, "minecart-docs*"))
            server.terminate
            server.wait.exit_code.should eq(0)
            (folders - Dir.glob(File.join(Dir.tempdir, "minecart-docs*"))).size.should eq(1)
          {% end %}
        ensure
          unless server.terminated?
            server.terminate
            server.wait
          end
        end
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
