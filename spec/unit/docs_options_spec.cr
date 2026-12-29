require "./spec_helper"
require "../../src/commands/docs"

module Shards::Commands
  describe Docs::Options do
    describe "#serve?" do
      it "is true with --serve, which `crystal docs` does not get" do
        options = Docs::Options.new(["--serve", "--project-name=garage"])

        options.serve?.should be_true
        options.crystal_args.should eq(["--project-name=garage"])
      end

      it "is false without it" do
        Docs::Options.new([] of String).serve?.should be_false
      end

      it "goes with every option except the output folder" do
        Docs::Options.new(["--serve", "--skip-llms", "-D", "docs"]).serve?.should be_true

        ["-oout", "--output=out", "-o out", "--output out", "-o", "--output", "--output="].each do |output|
          [["--serve"] + output.split, output.split + ["--serve"]].each do |args|
            error = expect_raises(Error) { Docs::Options.new(args) }
            expected = "--serve keeps its site in a temporary folder. Use --output without --serve."
            if args.last(2).in?(["-o", "--serve"], ["--output", "--serve"])
              expected = %(#{args[-2]} needs a folder, got "--serve". For a folder with that name: --output=--serve)
            end
            error.message.should eq(expected)
          end
        end
      end

      it "takes html as the format and refuses any other, or none" do
        [["--format=html"], ["--format", "html"], ["-f", "html"], ["-fhtml"]].each do |format|
          options = Docs::Options.new(["--serve"] + format)
          options.serve?.should be_true
          options.crystal_args.should eq(format)
        end

        {
          ["--format=json", "--serve"]    => "json",
          ["--serve", "--format=json"]    => "json",
          ["--serve", "--format", "json"] => "json",
          ["-f", "json", "--serve"]       => "json",
          ["--serve", "-fjson"]           => "json",
          ["--serve", "--format=HTML"]    => "HTML",
          ["--serve", "--format="]        => "",
          ["--serve", "--format"]         => "",
          ["--serve", "-f"]               => "",
          ["-f", "--serve"]               => "",
        }.each do |args, format|
          error = expect_raises(Error) { Docs::Options.new(args) }
          error.message.should eq("--serve needs --format=html, got #{format.inspect}")
        end
      end

      it "leaves the format to `crystal docs` without --serve" do
        [["--format=json"], ["--format", "json"], ["-f", "json"], ["-fjson"], ["--format"]].each do |args|
          Docs::Options.new(args).crystal_args.should eq(args)
        end
      end
    end

    describe "#port" do
      it "is the number after --port" do
        Docs::Options.new(["--serve", "--port", "9000"]).port.should eq(9000)
        Docs::Options.new(["--port=9001", "--serve"]).port.should eq(9001)
      end

      it "is 8808 unless one is given" do
        Docs::Options.new(["--serve"]).port.should eq(8808)
      end

      context "at the boundary" do
        it "takes 1 and 65535" do
          Docs::Options.new(["--serve", "--port", "1"]).port.should eq(1)
          Docs::Options.new(["--serve", "--port", "65535"]).port.should eq(65535)
        end
      end

      context "just past the boundary" do
        it "refuses 0, 65536, 65537 and what is not a number" do
          {"0", "65536", "65537", "-1", "http", ""}.each do |port|
            expect_raises(Error, "--port needs a number from 1 to 65535, got #{port.inspect}") do
              Docs::Options.new(["--serve", "--port", port])
            end
          end
        end

        it "refuses another option in place of the number" do
          expect_raises(Error, %(--port needs a number from 1 to 65535, got "--serve")) do
            Docs::Options.new(["--port", "--serve"])
          end
        end

        it "refuses --port as the last word" do
          expect_raises(Error, %(--port needs a number from 1 to 65535, got "")) do
            Docs::Options.new(["--serve", "--port"])
          end
        end

        it "refuses --port without --serve" do
          expect_raises(Error, "--port belongs to --serve. Use: minecart docs --serve --port 9000") do
            Docs::Options.new(["--port", "9000"])
          end
        end
      end
    end

    describe "#output_dir" do
      it "is docs unless a folder is given, and `crystal docs` gets the same one" do
        Docs::Options.new([] of String).output_dir.should eq("docs")

        [["-o", "out"], ["--output", "out"], ["-oout"], ["--output=out"]].each do |args|
          options = Docs::Options.new(args)
          options.output_dir.should eq("out")
          options.crystal_args.should eq(args)
        end
      end

      it "refuses a separate value that starts with a dash, and takes it after =" do
        [["-o", "--serve"], ["--output", "-x"], ["--output", "--skip-llms"], ["-o", "-"]].each do |args|
          error = expect_raises(Error) { Docs::Options.new(args) }
          error.message.should eq(%(#{args[0]} needs a folder, got "#{args[1]}". For a folder with that name: --output=#{args[1]}))
        end

        options = Docs::Options.new(["--output=--serve"])
        options.output_dir.should eq("--serve")
        options.serve?.should be_false
      end

      it "leaves an option without its folder for `crystal docs` to refuse" do
        options = Docs::Options.new(["--output"])

        options.output_dir.should eq("docs")
        options.crystal_args.should eq(["--output"])
      end
    end

    describe "#watched" do
      it "is the fixed list with the published agent files" do
        files = ["src", "docs-theme", "README.md", "Readme.md", "shard.yml", "shard.lock"]
        agent_files = [
          ".claude/CLAUDE.md", ".claude/agents", ".claude/skills", ".claude/commands", ".claude/settings.json", ".mcp.json",
        ]

        Docs::Options.new(["--serve"]).watched.should eq(files + agent_files)
        Docs::Options.new(["--serve", "--skip-agent-files"]).watched.should eq(files)
      end

      it "adds each source file by its name, and the prelude with and without .cr" do
        fixed = Docs::Options.new([] of String).watched
        {
          ["a.cr"]                       => ["a.cr"],
          ["--serve", "a.cr", "b/c"]     => ["a.cr", "b/c"],
          ["-s", "a.cr", "--no-color"]   => ["a.cr"],
          ["--prelude", "./pre"]         => ["./pre", "./pre.cr"],
          ["--prelude=./pre.cr", "a.cr"] => ["./pre.cr", "./pre.cr.cr", "a.cr"],
          ["--prelude", "--serve"]       => [] of String,
          ["--prelude"]                  => [] of String,
        }.each do |args, more|
          Docs::Options.new(args).watched.should eq(fixed + more)
        end
      end

      it "lists every option that takes a value in the next word" do
        Docs::Options::VALUE_OPTIONS.should eq({
          "--port", "--output", "-o", "--format", "-f", "--prelude", "--define", "-D", "--project-name", "--project-version",
          "--source-refname", "--source-url-pattern", "--json-config-url", "--canonical-base-url", "--base-path",
          "--sitemap-base-url", "-b", "--sitemap-priority", "--sitemap-changefreq", "--warnings", "--exclude-warnings",
        })
      end

      it "leaves out the value of every other option, in each form" do
        fixed = Docs::Options.new([] of String).watched
        (Docs::Options::VALUE_OPTIONS.to_a - ["--port", "--prelude", "--format", "-f"]).each do |option|
          [[option, "docs"], ["#{option}=docs"]].each do |args|
            options = Docs::Options.new(args)
            options.watched.should eq(fixed)
            options.crystal_args.should eq(args)
          end
        end
        Docs::Options.new(["-Ddocs", "-osite", "-fjson"]).watched.should eq(fixed)
      end
    end

    it "reads the three --skip options one by one" do
      names = ["--skip-ai-buttons", "--skip-agent-files", "--skip-llms"]
      names.each_with_index do |name, index|
        options = Docs::Options.new([name])

        [options.skip_ai_buttons?, options.skip_agent_files?, options.skip_llms?].should eq(Array.new(3) { |i| i == index })
        options.crystal_args.should be_empty
      end
    end
  end

  describe "Docs::HELP" do
    it "names every option that the command reads, and the theme file" do
      source = File.read(File.join(__DIR__, "../../src/commands/docs/options.cr"))
      options = source.lines.select(&.matches?(/^\s+when /)).join('\n').scan(/"(--?[a-z-]+)/).map(&.[1]).uniq!

      options.size.should eq(10)
      # `crystal docs --help` explains the prelude; it is read to watch its file.
      (options - ["--prelude"] + ["--port", "-h"]).each { |option| Docs::HELP.should contain(option) }
      Docs::HELP.should contain("docs-theme/style.css")
    end

    it "goes to the stream that the caller passes" do
      output = IO::Memory.new
      Docs.run(tmp_path, ["--help"], output)

      output.to_s.should eq(Docs::HELP + "\n")
    end
  end
end
