require "./spec_helper"
require "../../src/commands/docs"

private def respond(method : String, path : String, host : String? = "127.0.0.1:8808", output : IO::Memory = IO::Memory.new) : HTTP::Client::Response
  site = Shards::Commands::Docs::ServedSite.new(tmp_path, [] of String, File.join(tmp_path, "served")) do |folder|
    Dir.mkdir_p(folder)
    File.write(File.join(folder, "index.html"), "<body>Garäge</body>")
  end
  headers = HTTP::Headers.new
  headers["Host"] = host if host
  response = HTTP::Server::Response.new(output)
  context = HTTP::Server::Context.new(HTTP::Request.new(method, path, headers), response)
  compiler = Shards::Commands::Docs::Compiler.new(File.join(tmp_path, "messages"))
  Shards::Commands::Docs::Server.new(site, compiler, 8808_u16, IO::Memory.new).respond(context)
  response.close
  HTTP::Client::Response.from_io(output.rewind, ignore_body: method == "HEAD")
end

module Shards::Commands
  describe Docs::Server do
    describe "#respond" do
      it "answers GET with the page, which the browser does not keep" do
        response = respond("GET", "/?q=1")

        response.status.should eq(HTTP::Status::OK)
        response.body.should eq("<body>Garäge</body>")
        response.headers["Content-Type"].should eq("text/html; charset=utf-8")
        response.headers["Content-Length"].should eq("20")
        response.headers["Cache-Control"].should eq("no-store")
        response.headers["X-Content-Type-Options"].should eq("nosniff")
      end

      it "answers HEAD with the same length and no body" do
        sent = IO::Memory.new
        response = respond("HEAD", "/", output: sent)

        response.status.should eq(HTTP::Status::OK)
        response.headers["Content-Length"].should eq("20")
        sent.to_s.should end_with("\r\n\r\n")
      end

      it "takes the two names of this computer" do
        {"127.0.0.1", "127.0.0.1:8808", "localhost", "localhost:8808"}.each do |host|
          respond("GET", "/", host).status.should eq(HTTP::Status::OK)
        end
      end

      it "refuses any other name with 403" do
        {"docs.example", "127.0.0.1.docs.example", "127.0.0.2:8808", "", nil}.each do |host|
          response = respond("GET", "/", host)

          response.status.should eq(HTTP::Status::FORBIDDEN)
          response.body.should eq("Open the documentation at http://127.0.0.1:8808/\n")
        end
      end

      it "refuses any other method with 405" do
        {"POST", "PUT", "DELETE", "OPTIONS"}.each do |method|
          response = respond(method, "/")

          response.status.should eq(HTTP::Status::METHOD_NOT_ALLOWED)
          response.headers["Allow"].should eq("GET, HEAD")
          response.body.should eq("Use GET or HEAD.\n")
        end
      end
    end
  end
end
