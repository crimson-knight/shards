require "./spec_helper"
require "json"
require "../../src/commands/docs"

# A page with a heading and a table, as far as the script of the buttons looks
# at it. The script runs in Node.js; what a button opens is printed.
private PAGE = <<-'JS'
  function element(tag, text, more) {
    return Object.assign({ tagName: tag, textContent: text, querySelectorAll: function() { return []; } }, more);
  }
  function row(cells) { return { cells: cells.map(function(cell) { return element('TD', cell); }) }; }
  var parts = [element('H2', 'Prices'), element('TABLE', 'all', { rows: [
    row(['Method', ' Price ']), row(['open | close', '12']),
    row(['open\nlate', '12']), row(['open\r\n\nlate|close\rearly', '15'])
  ] })];
  var content = { querySelectorAll: function(selector) {
    return parts.filter(function(part) { return selector.split(', ').includes(part.tagName.toLowerCase()); });
  } };
  var window = { location: { pathname: process.argv[1] }, open: function(address) { opened.push(address); } };
  var document = {
    title: 'Garage',
    addEventListener: function() {},
    querySelector: function(selector) { return selector === '.main-content' ? content : null; },
  };
  var opened = [];
  JS

private def opened_by(button : String, path : String) : String
  script = Shards::Commands::Docs::AI_BUTTONS_JS.lchop("<script>").rchop("</script>")
  output = IO::Memory.new
  errors = IO::Memory.new
  code = "#{PAGE}\n#{script}\nwindow.#{button}();\nconsole.log(JSON.stringify(opened));"
  status = Process.run("node", ["-e", code, path], output: output, error: errors)
  fail errors.to_s unless status.success?
  Array(String).from_json(output.to_s).first
end

module Shards::Commands
  describe "Docs::AI_BUTTONS_JS" do
    if Process.find_executable("node")
      it "opens the Markdown copy of the page, index.md for the address of a folder" do
        {
          "/"                => "/index.md",
          "/docs/"           => "/docs/index.md",
          "/index.html"      => "/index.md",
          "/Garage/Car.html" => "/Garage/Car.md",
          "/Garage"          => "/Garage.md",
        }.each do |path, markdown|
          opened_by("__viewMarkdown", path).should eq(markdown)
        end
      end

      it "gives an assistant one row per line with pipes escaped inside cells" do
        address = opened_by("__openInClaude", "/")

        URI.decode(address).should end_with("## Prices\n\n| Method | Price |\n|---|---|\n| open \\| close | 12 |\n| open late | 12 |\n| open late\\|close early | 15 |\n\n")
      end
    else
      pending "runs the script of the buttons, which needs Node.js"
    end
  end
end
