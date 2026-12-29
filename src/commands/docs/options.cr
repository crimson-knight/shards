module Shards
  module Commands
    class Docs < Command
      HELP = <<-HELP
        minecart docs [<options>...] [<crystal_docs_options>]

        Generate the project's documentation with `crystal docs`, your colors, Markdown copies and AI assistant buttons.

        Options:
            --serve                   Open the documentation at a local address. Each refresh of a page shows the present code, README, shard.yml and docs-theme.
            --port N                  The port for --serve, from 1 to 65535 (default: 8808).
            -o DIR, --output=DIR      The folder for the generated site (default: docs). --serve uses a temporary folder instead.
            -f, --format=FORMAT       The format of `crystal docs`: html (default) or json. --serve shows html only.
            --skip-ai-buttons         Leave out the "Open in Claude/ChatGPT/Gemini" buttons.
            --skip-agent-files        Leave out the project's agent files (.claude/ and .mcp.json).
            --skip-llms               Leave out llms.txt, llms-full.txt and llms.json.
            -h, --help                Print this help.

        All other options go to `crystal docs`; `crystal docs --help` lists them.

        Colors and fonts:
            Put your own CSS in docs-theme/style.css. It comes last in the site's css/style.css, for example
                .sidebar { background-color: #0b1f33; }
        HELP

      # What the arguments of `minecart docs` ask for.
      struct Options
        DEFAULT_PORT = 8808_u16

        # The options whose value may be the next word. A word without a dash
        # that is no such value names a source file.
        VALUE_OPTIONS = {
          "--port", "--output", "-o", "--format", "-f", "--prelude", "--define", "-D", "--project-name", "--project-version",
          "--source-refname", "--source-url-pattern", "--json-config-url", "--canonical-base-url", "--base-path",
          "--sitemap-base-url", "-b", "--sitemap-priority", "--sitemap-changefreq", "--warnings", "--exclude-warnings",
        }

        getter output_dir : String = "docs"
        getter port : UInt16 = DEFAULT_PORT
        getter crystal_args = [] of String
        getter? skip_ai_buttons = false
        getter? skip_agent_files = false
        getter? skip_llms = false
        getter? serve = false
        getter? help = false

        @has_output = false
        @format = "html"
        @has_port = false
        @compiled_files = [] of String

        # Reads the command's own options from *args*. The rest, and the
        # output folder, are kept in `#crystal_args` for `crystal docs`.
        def initialize(args : Array(String))
          words = args.dup
          while word = words.shift?
            case word
            when "--serve"            then @serve = true
            when "--skip-ai-buttons"  then @skip_ai_buttons = true
            when "--skip-agent-files" then @skip_agent_files = true
            when "--skip-llms"        then @skip_llms = true
            when "--help"             then @help = true
            else                           read(word, words)
            end
          end

          raise Error.new("--port belongs to --serve. Use: minecart docs --serve --port #{@port}") if @has_port && !@serve
          raise Error.new("--serve keeps its site in a temporary folder. Use --output without --serve.") if @has_output && @serve
          raise Error.new("--serve needs --format=html, got #{@format.inspect}") if @format != "html" && @serve
        end

        # Returns the files and folders that the site is made of, as paths
        # from the project's folder. A folder stands for everything below it.
        # The compiler reads `Readme.md` when there is no `README.md`, and may
        # add `.cr` to the name of a prelude.
        def watched : Array(String)
          names = ["src", "docs-theme", "README.md", "Readme.md", "shard.yml", "shard.lock"]
          names.concat(AGENT_FILES.map(&.first)) unless skip_agent_files?
          names + @compiled_files
        end

        # Reads *word* and, when it is an option without its value, the value
        # from the front of *words*. What starts with a dash is no value.
        private def read(word : String, words : Array(String)) : Nil
          option, value = split(word)
          separate = value.nil? && option.in?(VALUE_OPTIONS) && !words.first?.try(&.starts_with?('-'))
          value = words.shift? if separate
          return use_port(value || words.first? || "") if option == "--port"

          @crystal_args << word
          @crystal_args << value if separate && value
          case option
          when "--output", "-o" then use_output(option, value, words.first?)
          when "--format", "-f" then @format = value || ""
          when "--prelude"      then @compiled_files << value << "#{value}.cr" if value
          else                       @compiled_files << word unless word.starts_with?('-')
          end
        end

        # Splits `--output=site` and `-osite` into the option and its value.
        private def split(word : String) : {String, String?}
          if word.starts_with?("--") && word.includes?('=')
            option, _, value = word.partition('=')
            {option, value}
          elsif word.size > 2 && word[0, 2].in?("-o", "-f")
            {word[0, 2], word[2..]}
          else
            {word, nil}
          end
        end

        private def use_port(value : String) : Nil
          port = value.to_u16?
          raise Error.new("--port needs a number from 1 to 65535, got #{value.inspect}") if port.nil? || port.zero?
          @port = port
          @has_port = true
        end

        private def use_output(option : String, folder : String?, following : String?) : Nil
          if folder.nil? && following
            raise Error.new("#{option} needs a folder, got #{following.inspect}. For a folder with that name: --output=#{following}")
          end
          @output_dir = folder if folder
          @has_output = true
        end
      end
    end
  end
end
