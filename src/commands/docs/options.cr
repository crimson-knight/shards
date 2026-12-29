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
            Put your own CSS in docs-theme/style.css. It can set the site's variables, for example
                :root { --sidebar-bg: #0b1f33; --link-color: #0c6b74; }
            The generated css/style.css begins with the list of all variables. Colors for dark mode go inside
                @media (prefers-color-scheme: dark) { :root { --link-color: #7dd9d0; } }
        HELP

      # What the arguments of `minecart docs` ask for.
      struct Options
        DEFAULT_PORT = 8808_u16

        getter output_dir = "docs"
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

        # Reads the command's own options from *args*. The rest, and the
        # output folder, are kept in `#crystal_args` for `crystal docs`.
        def initialize(args : Array(String))
          remaining = args.each
          while (arg = remaining.next).is_a?(String)
            case arg
            when "--serve"            then @serve = true
            when "--skip-ai-buttons"  then @skip_ai_buttons = true
            when "--skip-agent-files" then @skip_agent_files = true
            when "--skip-llms"        then @skip_llms = true
            when "--help"             then @help = true
            when "--port"
              value = remaining.next
              use_port(value.is_a?(String) ? value : "")
            when .starts_with?("--port=")
              use_port(arg.lchop("--port="))
            when "--output", "-o"
              @has_output = true
              @crystal_args << arg
              value = remaining.next
              next unless value.is_a?(String)
              @crystal_args << value
              use_output(value)
            when .starts_with?("--output=")
              @crystal_args << arg
              use_output(arg.lchop("--output="))
            when .starts_with?("-o")
              @crystal_args << arg
              use_output(arg.lchop("-o"))
            when "--format", "-f"
              @crystal_args << arg
              value = remaining.next
              @format = value.is_a?(String) ? value : ""
              @crystal_args << value if value.is_a?(String)
            when .starts_with?("--format=")
              @crystal_args << arg
              @format = arg.lchop("--format=")
            when .starts_with?("-f")
              @crystal_args << arg
              @format = arg.lchop("-f")
            else
              @crystal_args << arg
            end
          end

          raise Error.new("--port belongs to --serve. Use: minecart docs --serve --port #{@port}") if @has_port && !@serve
          raise Error.new("--serve keeps its site in a temporary folder. Use --output without --serve.") if @has_output && @serve
          raise Error.new("--serve needs --format=html, got #{@format.inspect}") if @format != "html" && @serve
        end

        private def use_port(value : String) : Nil
          port = value.to_u16?
          raise Error.new("--port needs a number from 1 to 65535, got #{value.inspect}") if port.nil? || port.zero?
          @port = port
          @has_port = true
        end

        private def use_output(folder : String) : Nil
          @output_dir = folder
          @has_output = true
        end
      end
    end
  end
end
