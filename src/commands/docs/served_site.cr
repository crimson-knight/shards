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
      #
      # A save that changes the content of a watched file or its modification
      # time is noticed at the next page. What is put back during one build
      # exactly as it was, time included, is noticed at its next change.
      class ServedSite
        # The files, folders and links that make up the site, each with what
        # it is, its content and the time of its last change.
        alias State = Hash(String, String)

        record Answer, status : HTTP::Status, content_type : String, body : String

        # A finished site: its folder, the names of its files, and the state of
        # the project it was built from. That is `nil` when the project changed
        # during the build.
        private record Site, folder : String, names : Set(String), built_from : State?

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

        @site : Site? = nil
        @build_error : String? = nil
        @failed_from : State? = nil
        @builds = 0_u64 # finished ones, failed ones too
        @lock = Mutex.new

        # Full paths of what the site is made of.
        @watched : Array(String)

        # The folders of earlier builds that could not be removed yet.
        @remaining_folders = [] of String

        # Serves the documentation of the project in *project*, which is made
        # of the paths *watched* in it (see `Options#watched`). *folder* holds
        # the finished site and belongs to this object. The block builds the
        # site into the folder it gets, and raises `Shards::Error` with the
        # compiler's message when it cannot.
        def initialize(project : String, watched : Array(String), @folder : String, &@build : String -> Nil)
          @watched = watched.map { |name| File.expand_path(name, project) }
        end

        # Returns whether a site built from *recorded* shows the project as it
        # is in *present*. There is no site yet when *recorded* is `nil`.
        #
        # ```
        # ServedSite.current?({"README.md" => "file a1"}, {"README.md" => "file a1"}) # => true
        # ServedSite.current?({"README.md" => "file a1"}, {"README.md" => "missing"}) # => false
        # ```
        def self.current?(recorded : State?, present : State) : Bool
          recorded == present
        end

        # Returns the state of the project now. A path that is absent is part
        # of it, so it is noticed when it appears.
        def present_state : State
          state = State.new
          @watched.each { |watched| each_path(watched) { |path| state[path] = entry(path) } }
          state
        end

        # Returns what *path* is now, in one line.
        private def entry(path : String) : String
          link = "link to #{File.readlink(path)}, " if File.symlink?(path)
          return "#{link}missing" unless file_info = File.info?(path)

          kind = file_info.file? ? "file #{digest(path)}" : file_info.type.to_s
          "#{link}#{kind}, #{file_info.modification_time.to_unix_ns}"
        rescue ex : File::Error
          "#{link}#{ex.class}"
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
          builds_at_arrival = @builds

          @lock.synchronize do
            bring_up_to_date(waited: builds_at_arrival != @builds) if page
            error = @build_error if page

            if (site = @site) && site.names.includes?(name)
              body = File.read(File.join(site.folder, name))
              body = with_error(name, body, error) if error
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
          @lock.synchronize do
            next unless error = removal_error(@folder)
            Log.warn { "#{@folder} could not be removed (#{error.message}). Remove it by hand." }
          end
        end

        # Builds the site when the project changed. A request that *waited*
        # while the same files failed to build gets that error.
        private def bring_up_to_date(waited : Bool) : Nil
          present = present_state
          return if waited && @build_error && @failed_from == present

          @build_error = nil
          return if ServedSite.current?(@site.try(&.built_from), present)

          build_from(present)
        rescue ex : Error | IO::Error
          @failed_from = present
          @build_error = first_error(ex.message || ex.class.name)
          Log.error { @build_error }
        end

        # Builds into a new folder. The finished site changes in one step, and
        # only when the new one is complete. What is saved while the build runs
        # counts as a change at the next refresh.
        private def build_from(present : State) : Nil
          @remaining_folders.select! { |remaining| removal_error(remaining) }
          folder = File.join(@folder, "site#{@builds}")
          @build.call(folder)
          names = names_below(folder)
          raise Error.new("crystal docs wrote no index.html") unless names.includes?("index.html")

          built_from = present if present_state == present
          replaced = @site.try(&.folder)
          @site = Site.new(folder, names, built_from)
        ensure
          @builds += 1
          outdated = folder == @site.try(&.folder) ? replaced : folder
          remove(outdated) if outdated
        end

        # Removes *outdated*, or keeps its name for the next build.
        private def remove(outdated : String) : Nil
          return unless error = removal_error(outdated)
          @remaining_folders << outdated
          Log.warn { "#{outdated} could not be removed (#{error.message}). It is tried again before the next build." }
        end

        # Removes *folder* and returns the error when it stays.
        private def removal_error(folder : String) : File::Error?
          FileUtils.rm_r(folder)
        rescue ex : File::Error
          ex if Dir.exists?(folder)
        end

        # Returns the names of the files of a finished site, as its addresses
        # have them. Raises when something goes while it is listed.
        protected def names_below(folder : String) : Set(String)
          names = Set(String).new
          Dir.each_child(folder) do |name|
            path = File.join(folder, name)
            if File.info(path).directory?
              names_below(path).each { |below| names << "#{name}/#{below}" }
            else
              names << name
            end
          end
          names
        end

        # Calls the block with *path* and everything below it. Linked folders
        # are entered, as the compiler does, except one that is already open on
        # the way from the root: that is a loop. What is removed since it was
        # listed is left out; the next state differs from this one.
        private def each_path(path : String, open_folders = Set(String).new, &block : String ->) : Nil
          block.call(path)
          return unless folder?(path)

          folder = File.realpath(path)
          return unless open_folders.add?(folder)
          begin
            Dir.each_child(path) { |name| each_path(File.join(path, name), open_folders, &block) }
          ensure
            open_folders.delete(folder)
          end
        rescue File::NotFoundError
        end

        private def folder?(path : String) : Bool
          File.directory?(path)
        rescue File::Error
          false # a link that leads to itself
        end

        # The compiler stops at its first error. Notes that it prints before
        # that error are left out, and so are the color codes that older
        # compilers send even when nobody watches a terminal.
        private def first_error(output : String) : String
          lines = output.gsub(/\e\[[\d;]*m/, "").lines
          first = lines.index { |line| line.starts_with?("In ") || line.starts_with?("Error: ") || line.starts_with?("Syntax error ") }
          lines[(first || 0)..].join('\n').strip
        end

        # Shows *error* above the text of *page*: in the main content of a page
        # that Crystal wrote, and at the very top of a page among the agent
        # files, which has any form.
        private def with_error(name : String, page : String, error : String) : String
          box = error_box(error, "This is the last documentation that could be built.")
          return "#{box}\n#{page}" if name.starts_with?("agent-files/") || !page.includes?(MAIN_CONTENT)

          page.sub(MAIN_CONTENT) { "#{MAIN_CONTENT}\n#{box}" }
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
