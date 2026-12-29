require "http/server"
require "./served_site"

module Shards
  module Commands
    class Docs < Command
      # Shows a `ServedSite` at a local address until the program is stopped.
      class Server
        HOST = "127.0.0.1"

        def initialize(@site : ServedSite, @port : UInt16)
        end

        # Builds the site, prints its address and serves it until interrupted.
        def run : Nil
          server = HTTP::Server.new { |context| respond(context) }
          begin
            server.bind_tcp(HOST, @port)
          rescue ex : Socket::BindError
            raise Error.new("Port #{@port} on #{HOST} cannot be used (#{ex.os_error}). Choose another one: minecart docs --serve --port N")
          end
          Process.on_terminate { server.close }

          Log.info { "Generating documentation..." }
          @site.answer("/")
          return if server.closed?

          puts "Documentation: http://#{HOST}:#{@port}/ (Ctrl+C stops it)"
          STDOUT.flush
          server.listen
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
