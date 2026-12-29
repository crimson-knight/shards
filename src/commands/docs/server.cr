require "http/server"
require "./compiler"
require "./served_site"

module Shards
  module Commands
    class Docs < Command
      # Shows a `ServedSite` at a local address until the program is stopped.
      class Server
        HOST = "127.0.0.1"

        # Serves *site* on *port* and prints the address to *output*. The
        # server ends *compiler*, which builds the site, when it is
        # interrupted. The caller keeps *site* and closes it after `#run`.
        def initialize(@site : ServedSite, @compiler : Compiler, @port : UInt16, @output : IO)
        end

        # Builds the site, prints its address and serves it until interrupted.
        def run : Nil
          server = HTTP::Server.new { |context| respond(context) }
          begin
            server.bind_tcp(HOST, @port)
          rescue ex : Socket::BindError
            raise Error.new("Port #{@port} on #{HOST} cannot be used (#{ex.os_error}). Choose another one: minecart docs --serve --port N")
          end
          Process.on_terminate { stop(server) }

          Log.info { "Generating documentation..." }
          @site.answer("/")
          return if server.closed?

          @output.puts "Documentation: http://#{HOST}:#{@port}/ (Ctrl+C stops it)"
          @output.flush
          server.listen
        end

        # Takes no further request and ends a build that is running, because
        # the program ends only when the build does.
        private def stop(server : HTTP::Server) : Nil
          server.close unless server.closed?
          @compiler.stop
        end

        # Answers one request. Another site that points its own name at this
        # computer is refused, so it cannot read the documentation.
        def respond(context : HTTP::Server::Context) : Nil
          request = context.request
          answer =
            if !request.hostname.in?(HOST, "localhost")
              ServedSite::Answer.new(:forbidden, ServedSite::CONTENT_TYPES[".txt"], "Open the documentation at http://#{HOST}:#{@port}/\n")
            elsif !request.method.in?("GET", "HEAD")
              context.response.headers["Allow"] = "GET, HEAD"
              ServedSite::Answer.new(:method_not_allowed, ServedSite::CONTENT_TYPES[".txt"], "Use GET or HEAD.\n")
            else
              @site.answer(request.path)
            end

          response = context.response
          response.status = answer.status
          response.content_type = answer.content_type
          response.headers["Cache-Control"] = "no-store"
          response.headers["X-Content-Type-Options"] = "nosniff"
          response.content_length = answer.body.bytesize
          response.print(answer.body) unless request.method == "HEAD"
        end
      end
    end
  end
end
