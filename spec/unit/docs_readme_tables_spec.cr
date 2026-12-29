require "./spec_helper"
require "../../src/commands/docs"

private def render(html : String) : String
  Shards::Commands::Docs::ReadmeTables.render(html)
end

private def table(header : String, rows : Array(String) = [] of String) : String
  "<table>\n<thead>\n<tr>#{header}</tr>\n</thead>\n<tbody>\n#{rows.join { |row| "<tr>#{row}</tr>\n" }}</tbody>\n</table>"
end

module Shards::Commands
  describe Shards::Commands::Docs::ReadmeTables do
    describe ".render" do
      context "at the boundary of one column and no body rows" do
        it "takes one column, one dash and no body row" do
          render("<p>| a |\n|-|</p>").should eq("<table>\n<thead>\n<tr><th>a</th></tr>\n</thead>\n<tbody>\n</tbody>\n</table>")
        end
      end

      context "just past the boundary of a complete table" do
        it "keeps empty input and a lone header unchanged" do
          render("").should eq("")
          render("<p>| a |</p>").should eq("<p>| a |</p>")
        end

        it "keeps the paragraph when a tag or a comment does not end in its cell" do
          {
            "a pipe at each line end inside an attribute" => %(| Key |\n|---|\n| <img src="key.png" alt="A|\n|B" /> |),
            "the same inside single quotes"               => %(| Key |\n|---|\n| <img alt='A|\n|B'> |),
            "a pipe between two attributes"               => %(| Key | Value |\n|---|---|\n| <img alt="A" | title="B"> |),
            "a pipe in the closing tag"                   => %(| Key | Value |\n|---|---|\n| <em>A</em | > |),
            "a pipe in a comment"                         => %(| Key | Value |\n|---|---|\n| <!-- A | B --> |),
            "a comment over two rows"                     => %(| Key |\n|---|\n| <!-- A |\n| B --> |),
            "a comment in one cell"                       => %(| Key |\n|---|\n| <!-- A --> |),
          }.each do |name, text|
            fail name unless render("<p>#{text}</p>") == "<p>#{text}</p>"
          end
        end

        it "keeps the paragraph when a pipe splits an image attribute" do
          html = %(<p>| Key | Value |\n|---|---|\n| <img src="key.png" alt="A|B" /> |</p>)
          result = render(html)
          result.should eq(%(<p>| Key | Value |\n|---|---|\n| <img src="key.png" alt="A|B" /> |</p>))
          result.should_not contain("</td><td>")

          quoted = %(<p>| Key | Value |\n|---|---|\n| <img alt="A>B|C" /> |</p>)
          render(quoted).should eq(%(<p>| Key | Value |\n|---|---|\n| <img alt="A>B|C" /> |</p>))
        end
      end

      it "starts a second cell after an intact image" do
        html = %(<p>| Key | Value |\n|---|---|\n| <img src="key.png" alt="A" /> | B |</p>)
        render(html).should eq(%(<table>\n<thead>\n<tr><th>Key</th><th>Value</th></tr>\n</thead>\n<tbody>\n<tr><td><img src="key.png" alt="A" /></td><td>B</td></tr>\n</tbody>\n</table>))
      end

      it "requires nested tags to close in reverse order before the cell ends" do
        outer, inner = "<strong>", "<em>"
        close_inner, close_outer = "</em>", "</strong>"
        list_of_cases = [
          {["x"], "<table>\n<thead>\n<tr><th>x</th></tr>\n</thead>\n<tbody>\n</tbody>\n</table>"},
          {[outer, "x"], "<p>|<strong>x|\n|-|</p>"},
          {[outer, inner, "x"], "<p>|<strong><em>x|\n|-|</p>"},
          {[outer, inner, "x", close_inner], "<p>|<strong><em>x</em>|\n|-|</p>"},
          {[outer, inner, "x", close_inner, close_outer], "<table>\n<thead>\n<tr><th><strong><em>x</em></strong></th></tr>\n</thead>\n<tbody>\n</tbody>\n</table>"},
          {[outer, inner, "x", close_outer, close_inner], "<p>|<strong><em>x</strong></em>|\n|-|</p>"},
          {[outer, "x", close_outer, inner], "<p>|<strong>x</strong><em>|\n|-|</p>"},
        ]
        elapsed = Time.measure do
          list_of_cases.each do |parts, expected|
            render("<p>|#{parts.join}|\n|-|</p>").should eq(expected)
          end
        end
        STDOUT.puts "Tag walk ran #{list_of_cases.size} cases in #{elapsed.total_seconds} seconds"
      end

      it "shows the rows of a table as rows" do
        html = "<h1>Garage</h1>\n<p>| Day | Hours |\n|---|---|\n| Monday | <strong>8</strong> to 5 |</p>"

        render(html).should eq("<h1>Garage</h1>\n" + table(
          "<th>Day</th><th>Hours</th>", ["<td>Monday</td><td><strong>8</strong> to 5</td>"]))
      end

      it "aligns the columns as the README says" do
        render("<p>|a|b|c|d|\n|:--|:-:|--:| --- |</p>").should eq(table(
          %(<th style="text-align: left">a</th><th style="text-align: center">b</th><th style="text-align: right">c</th><th>d</th>)))
      end

      it "drops line breaks between rows" do
        render("<p>| a | b |<br />\n|---|---|\n| c | d |</p>").should eq(table("<th>a</th><th>b</th>", ["<td>c</td><td>d</td>"]))
      end

      it "allows an image, a line break and an empty cell" do
        html = %(<p>| a | b |\n|---|---|\n| <img src="y.png" alt="x" /><br> | |</p>)

        render(html).should eq(table("<th>a</th><th>b</th>", [%(<td><img src="y.png" alt="x" /><br></td><td></td>)]))
      end

      it "shows a table in a quotation, and each of two tables" do
        html = "<p>| a |\n|---|</p>"

        render("<blockquote>\n#{html}\n</blockquote>\n#{html}").should eq(
          "<blockquote>\n#{table("<th>a</th>")}\n</blockquote>\n#{table("<th>a</th>")}")
      end

      it "leaves every other paragraph as it is" do
        {
          "one row only"                         => "| a |",
          "a line before the header"             => "Open:\n| a |\n|---|",
          "a header without its first pipe"      => "a | b |\n|---|---|",
          "a header without its last pipe"       => "| a | b\n|---|---|",
          "a row without its first pipe"         => "| a | b |\n|---|---|\nc | d |",
          "a row without its last pipe"          => "| a | b |\n|---|---|\n| c | d",
          "a delimiter row without a pipe"       => "| a |\n---",
          "another second line"                  => "| a | b |\n|---|-x-|",
          "a delimiter cell without a dash"      => "| a | b |\n|---|:|",
          "a header with one cell more"          => "| a | b | c |\n|---|---|",
          "a header with one cell less"          => "| a |\n|---|---|",
          "a row with one cell more"             => "| a | b |\n|---|---|\n| c | d | e |",
          "a row with one cell less"             => "| a | b |\n|---|---|\n| c |",
          "a last row with one cell less"        => "| a | b |\n|---|---|\n| c | d |\n| e |",
          "a pipe in a cell of the header"       => "| open | close | b |\n|---|---|\n| c | d |",
          "a pipe in the row after the header"   => "| a | b |\n|---|---|\n| <code>open \\| close</code> | d |",
          "a pipe in a later row"                => "| a | b |\n|---|---|\n| c | d |\n| open | close | d |",
          "a tag over two cells"                 => "| <em>a | b</em> |\n|---|---|",
          "a tag that stays open"                => "| <em>a | b |\n|---|---|",
          "a tag that is closed by another one"  => "| <em>a</strong> | b |\n|---|---|",
          "a tag that is closed and never opens" => "| a</em> | b |\n|---|---|",
        }.each do |name, text|
          fail name unless render("<p>#{text}</p>") == "<p>#{text}</p>"
        end
      end

      it "leaves a table in a code block" do
        html = "<pre><code class=\"language-crystal\">| a |\n|---|</code></pre>"

        render(html).should eq(html)
      end
    end
  end
end
