require "./spec_helper"
require "../../src/commands/docs"

private CRYSTAL_BIN = ENV.fetch("CRYSTAL", "crystal")

private README = <<-MARKDOWN
  # Garage

  | Method | Price |
  |:-------|------:|
  | `open` | 12 |

  | Key | Use |
  |-----|-----|
  | `open \\| close` | both |
  MARKDOWN

private def write(name : String, text : String) : Nil
  Dir.mkdir_p(File.dirname(name))
  File.write(name, text)
end

private def write_garage : Nil
  write "shard.yml", "name: garage\nversion: 0.1.0\n"
  write "README.md", README
  write "src/garage.cr", <<-CRYSTAL
    # The garage.
    module Garage
      # A car in the garage.
      class Car
      end

      # Opens the doors.
      def self.open(day : Int32) : Bool
        true
      end
    end
    CRYSTAL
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

describe Shards::Commands::Docs do
  describe "#run" do
    it "has only the project's own text on the index page, with its table" do
      Dir.cd(application_path) do
        write_garage
        run "shards docs"

        index = File.read("docs/index.html")
        index.should_not contain("minecart")
        index.should_not contain("Minecart")
        index.should contain(%(<thead>\n<tr><th style="text-align: left">Method</th><th style="text-align: right">Price</th></tr>))
        index.should contain(%(<td style="text-align: left"><code>open</code></td><td style="text-align: right">12</td>))
        index.should_not contain("|:---")
        # A pipe in a cell: this table stays as Crystal wrote it.
        index.should contain("<p>| Key | Use |\n|-----|-----|\n| <code>open \\| close</code> | both |</p>")

        # The Markdown copy keeps the table as Markdown.
        File.read("docs/index.md").should contain("|:-------|------:|")
      end
    end

    context "at the boundary of the site root" do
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
    end

    context "just past the boundary of the site root" do
      it "links a nested type to the root exports and writes its buttons and Markdown copy" do
        Dir.cd(application_path) do
          write_garage
          run "shards docs"

          page = File.read("docs/Garage/Car.html")
          page.should contain("window.__openInClaude()")
          page.should contain("window.__openInChatGPT()")
          page.should contain("window.__openInGemini()")
          page.should contain("window.__viewMarkdown()")
          page.should contain(%(<a class="ai-btn resource-btn" href="../llms.txt">llms.txt</a>))
          page.should_not contain(%(href="llms.txt"))
          File.read("docs/Garage/Car.md").should contain("A car in the garage.")
          File.read("docs/llms.txt").should contain("- /Garage/Car.md\n")
        end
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
        called["index.html"].should contain(%(<th style="text-align: right">Price</th>))
        called.should eq(site_files("built"))
      end
    end
  end
end
