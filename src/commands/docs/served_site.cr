require "digest/sha256"
require "file_utils"
require "html"
require "http/status"
require "uri"
require "../../errors"

module Shards
  module Commands
    class Docs < Command
      # The documentation site behind `minecart docs --serve`.
      #
      # A page is answered from the finished site. When the project changed
      # since that site was built, it is built again first. One request is
      # answered at a time, so requests that arrive during a build wait for it
      # and then see its result.
      class ServedSite
        # The files that make up the site, each with the SHA-256 of its content.
        alias State = Hash(String, String)

        record Answer, status : HTTP::Status, content_type : String, body : String

        # What the site is made of, next to the files named on the command
        # line. A folder stands for every file below it.
        WATCHED = {
          "src", "docs-theme", "README.md", "shard.yml", "shard.lock", ".mcp.json", ".claude/CLAUDE.md",
          ".claude/settings.json", ".claude/agents", ".claude/skills", ".claude/commands",
        }

        CONTENT_TYPES = {
          ".html" => "text/html; charset=utf-8",
          ".css"  => "text/css; charset=utf-8",
          ".js"   => "text/javascript; charset=utf-8",
          ".json" => "application/json",
          ".md"   => "text/plain; charset=utf-8",
          ".txt"  => "text/plain; charset=utf-8",
        }

        private MAIN_CONTENT = %(<div class="main-content">)

        NOT_FOUND = "This path is not in the documentation.\n"

        @site : String
        @built_from : State? = nil
        @build_error : String? = nil
        @served_files = Set(String).new
        @lock = Mutex.new

        # Serves the documentation of the project in *project*. *folder* holds
        # the finished site and belongs to this object. The block builds the
        # site into the folder it gets, and raises `Shards::Error` with the
        # compiler's message when it cannot.
        def initialize(@project : String, @named_files : Array(String), @folder : String, &@build : String -> Nil)
          @site = File.join(@folder, "site")
        end

        # Returns whether a site built from *recorded* shows the project as it
        # is in *present*. There is no site yet when *recorded* is `nil`.
        #
        # ```
        # ServedSite.current?({"README.md" => "a1"}, {"README.md" => "a1"}) # => true
        # ServedSite.current?({"README.md" => "a1"}, {"README.md" => "b2"}) # => false
        # ```
        def self.current?(recorded : State?, present : State) : Bool
          recorded == present
        end

        # Returns the state of the project's files now.
        def present_state : State
          state = State.new
          (WATCHED.to_a + @named_files).each do |name|
            each_file(File.expand_path(name, @project)) do |file|
              state[file] = digest(file)
            rescue File::NotFoundError
              # Removed since the folder was listed: it is not in this state.
            end
          end
          state
        end

        # Returns the SHA-256 of the content of *file*.
        protected def digest(file : String) : String
          Digest::SHA256.hexdigest(File.read(file))
        end

        # Answers a request for *path*, the path of a URL. Opening a page
        # (`/`, or a path that ends in `/` or `.html`) builds the site first
        # when the project changed; the other files come from the finished site.
        def answer(path : String) : Answer
          name = URI.decode(path).lchop('/')
          name += "index.html" if name.empty? || name.ends_with?('/')
          page = name.ends_with?(".html")

          @lock.synchronize do
            bring_up_to_date if page
            error = @build_error if page

            if @served_files.includes?(name)
              body = File.read(File.join(@site, name))
              body = with_error(body, error) if error
              Answer.new(:ok, CONTENT_TYPES.fetch(File.extname(name), "application/octet-stream"), body)
            elsif error
              Answer.new(:internal_server_error, CONTENT_TYPES[".html"], error_page(error))
            else
              Answer.new(:not_found, CONTENT_TYPES[".txt"], NOT_FOUND)
            end
          end
        end

        # Waits for a build that is still running, then removes the site.
        def close : Nil
          @lock.synchronize { FileUtils.rm_rf(@folder) }
        end

        private def bring_up_to_date : Nil
          # Read before the build: what is saved while it runs counts as a
          # change at the next refresh.
          present = present_state
          @build_error = nil
          return if ServedSite.current?(@built_from, present)

          next_site = File.join(@folder, "next")
          FileUtils.rm_rf(next_site)
          @build.call(next_site)
          raise Error.new("crystal docs wrote no index.html") unless File.exists?(File.join(next_site, "index.html"))

          FileUtils.rm_rf(@site)
          File.rename(next_site, @site)
          @served_files = files_below(@site)
          @built_from = present
        rescue ex : Error | IO::Error
          @build_error = first_error(ex.message || ex.class.name)
          Log.error { @build_error }
        end

        private def files_below(folder : String) : Set(String)
          files = Set(String).new
          each_file(folder) { |file| files << Path[file].relative_to(folder).to_posix.to_s }
          files
        end

        # Yields *path* when it is a file, or each file below it when it is a
        # folder. Linked folders are followed, as the compiler does; each
        # folder is read once.
        private def each_file(path : String, & : String ->) : Nil
          pending = [path]
          seen = Set(String).new
          while current = pending.pop?
            if File.file?(current)
              yield current
            elsif File.directory?(current) && seen.add?(File.realpath(current))
              Dir.each_child(current) { |name| pending << File.join(current, name) }
            end
          end
        end

        # The compiler stops at its first error. Notes that it prints before
        # that error are left out, and so are the color codes that older
        # compilers send even when nobody watches a terminal.
        private def first_error(output : String) : String
          lines = output.gsub(/\e\[[\d;]*m/, "").lines
          first = lines.index { |line| line.starts_with?("In ") || line.starts_with?("Error: ") || line.starts_with?("Syntax error ") }
          lines[(first || 0)..].join('\n').strip
        end

        # Shows *error* above the text of *page*. A page of its own, such as an
        # HTML file among the agent files, may have only a body.
        private def with_error(page : String, error : String) : String
          place = page.includes?(MAIN_CONTENT) ? MAIN_CONTENT : /<body[^>]*>/
          page.sub(place) { |opening| "#{opening}\n#{error_box(error, "This is the last documentation that could be built.")}" }
        end

        private def error_page(error : String) : String
          <<-HTML
            <!DOCTYPE html>
            <html lang="en">
            <head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Documentation error</title></head>
            <body style="font-family: sans-serif; margin: 24px">
            #{error_box(error, "There is no documentation for this page yet.")}
            </body>
            </html>
            HTML
        end

        private def error_box(error : String, shown : String) : String
          <<-HTML
            <div role="alert" style="margin: 16px 0; padding: 12px 16px; border: 2px solid #c62828; border-radius: 6px; background: #fff5f5; color: #5f1111">
            <strong>The documentation could not be built from the present files.</strong> #{shown} Correct the error and refresh.
            <pre style="margin: 12px 0 0; padding: 0; border: 0; background: none; color: inherit; overflow: auto">#{HTML.escape(error)}</pre>
            </div>
            HTML
        end
      end
    end
  end
end
