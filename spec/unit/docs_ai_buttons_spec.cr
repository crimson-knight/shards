require "./spec_helper"
require "json"
require "../../src/commands/docs"

# A page with a heading and a table, as far as the script of the buttons looks
# at it. The script runs in Node.js; what a button opens is printed.
private PAGE = <<-'JS'
  // An element holds texts and elements, as in a browser: a BR has no text.
  function element(tag, ...nodes) {
    var self = {
      tagName: tag,
      nodes: nodes,
      get textContent() { return self.nodes.map(function(node) { return node.textContent ?? node; }).join(''); },
      get rows() { return self.querySelectorAll('tr'); },
      get cells() { return self.querySelectorAll('th, td'); },
      cloneNode: function(deep) {
        return element(tag, ...(deep ? self.nodes.map(function(node) { return node.cloneNode ? node.cloneNode(true) : node; }) : []));
      },
      querySelectorAll: function(selector) {
        return self.nodes.filter(function(node) { return node.tagName; }).flatMap(function(node) {
          node.replaceWith = function(text) { self.nodes[self.nodes.indexOf(node)] = text; };
          var own = selector.split(', ').includes(node.tagName.toLowerCase()) ? [node] : [];
          return own.concat(node.querySelectorAll(selector));
        });
      },
    };
    return self;
  }
  function row(...cells) { return element('TR', ...cells.map(function(cell) { return element('TD', ...[].concat(cell)); })); }
  var br = function() { return element('BR'); };
  var content = element('DIV',
    element('H1', 'Garage', br(), 'Car'),
    element('H2', 'All', br(), 'prices'),
    element('P', 'Open daily,', br(), 'also ', element('EM', 'late', br(), 'at night')),
    element('PRE', 'car.open\n  car.close'),
    element('TABLE',
      row('Method', ' Price '), row('open | close', '12'),
      row('open\nlate', '12'), row('open\r\n\nlate|close\rearly', '15'),
      row(['open', br(), 'late'], '16'), row([element('EM', 'open', br()), ' ', br(), 'late  now'], '17')),
    element('DL', element('DT', 'open', br(), 'close')));
  var window = { location: { pathname: process.argv[1] }, open: function(address) { opened.push(address); } };
  var document = {
    title: 'Garage',
    addEventListener: function() {},
    querySelector: function(selector) {
      return { '.main-content': content, 'h1.type-name': content.nodes[0] }[selector] || null;
    },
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

      it "gives an assistant one row per line, pipes escaped, and a space or line for each break" do
        address = opened_by("__openInClaude", "/")

        URI.decode(address).split("documentation:\n\n", 2).last.should eq(<<-MARKDOWN + "\n\n")
          # Garage
          Car

          ## All
          prices

          Open daily,
          also late
          at night

          ```
          car.open
            car.close
          ```

          | Method | Price |
          |---|---|
          | open \\| close | 12 |
          | open late | 12 |
          | open late\\|close early | 15 |
          | open late | 16 |
          | open late now | 17 |

          - `open
          close`
          MARKDOWN
      end
    else
      pending "runs the script of the buttons, which needs Node.js"
    end
  end
end
