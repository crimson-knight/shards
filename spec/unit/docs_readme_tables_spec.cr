require "./spec_helper"
require "../../src/commands/docs"

private def render(html : String, readme : String) : String
  Shards::Commands::Docs::ReadmeTables.render(html, readme)
end

private def table(header : String, rows : Array(String) = [] of String) : String
  "<table>\n<thead>\n<tr>#{header}</tr>\n</thead>\n<tbody>\n#{rows.join { |row| "<tr>#{row}</tr>\n" }}</tbody>\n</table>"
end

module Shards::Commands
  describe Docs::ReadmeTables do
    describe ".render" do
      it "shows the rows of a table as rows" do
        readme = "| Day | Hours |\n|---|---|\n| Monday | **8** to 5 |\n"
        html = "<h1>Garage</h1>\n<p>| Day | Hours |\n|---|---|\n| Monday | <strong>8</strong> to 5 |</p>"

        render(html, readme).should eq("<h1>Garage</h1>\n" + table(
          "<th>Day</th><th>Hours</th>", ["<td>Monday</td><td><strong>8</strong> to 5</td>"]))
      end

      it "aligns the columns as the README says" do
        readme = "|a|b|c|d|\n|:--|:-:|--:|---|"

        render("<p>#{readme}</p>", readme).should eq(table(
          %(<th style="text-align: left">a</th><th style="text-align: center">b</th><th style="text-align: right">c</th><th>d</th>)))
      end

      it "keeps an escaped pipe in its cell, in text and in code" do
        readme = "| Call | Use |\n|---|---|\n| `a \\| b` | c \\| d |"
        html = "<p>| Call | Use |\n|---|---|\n| <code>a \\| b</code> | c | d |</p>"

        render(html, readme).should eq(table("<th>Call</th><th>Use</th>", ["<td><code>a | b</code></td><td>c | d</td>"]))
      end

      it "separates cells at a pipe after an escaped backslash" do
        readme = "a | b\n--|--\nC:\\\\| d"

        render("<p>a | b\n--|--\nC:\\| d</p>", readme).should eq(table("<th>a</th><th>b</th>", ["<td>C:\\</td><td>d</td>"]))
      end

      it "keeps the text before the table and drops line breaks between rows" do
        readme = "Open:\n| a | b |  \n|---|---|\n| c | d |"
        html = "<p>Open:\n| a | b |<br />\n|---|---|\n| c | d |</p>"

        render(html, readme).should eq("<p>Open:</p>\n" + table("<th>a</th><th>b</th>", ["<td>c</td><td>d</td>"]))
      end

      it "shows each table with its own source" do
        readme = "| a \\| b | c |\n|---|---|\n\ntext\n\n| a | b \\| c |\n|---|---|\n"
        html = "<p>| a | b | c |\n|---|---|</p>\n<p>text</p>\n<p>| a | b | c |\n|---|---|</p>"

        render(html, readme).should eq(
          table("<th>a | b</th><th>c</th>") + "\n<p>text</p>\n" + table("<th>a</th><th>b | c</th>"))
      end

      it "finds the table below other lines with as many pipes" do
        readme = "x \\| y\nz | w\n\na | b\n--|--"
        html = "<p>x | y\nz | w</p>\n<p>a | b\n--|--</p>"

        render(html, readme).should eq("<p>x | y\nz | w</p>\n" + table("<th>a</th><th>b</th>"))
      end

      it "allows an image and a line break in a cell" do
        readme = "| a |\n|---|\n| ![x](y.png)<br> |"
        html = %(<p>| a |\n|---|\n| <img src="y.png" alt="x" /><br> |</p>)

        render(html, readme).should eq(table("<th>a</th>", [%(<td><img src="y.png" alt="x" /><br></td>)]))
      end

      context "at the boundary" do
        it "takes a table of one column and no body row" do
          render("<p>| a |\n|-|</p>", "| a |\n|-|").should eq(table("<th>a</th>"))
        end

        it "fills up a short row and cuts a long one" do
          readme = "| a | b |\n|---|---|\n| c |\n| d | e | f |"

          render("<p>#{readme}</p>", readme).should eq(table("<th>a</th><th>b</th>", ["<td>c</td><td></td>", "<td>d</td><td>e</td>"]))
        end
      end

      context "just past the boundary" do
        it "leaves the paragraph as it is" do
          {
            "| a | b |\n|---|---|---|",      # one more below the header
            "| a | b |\n|---|",              # one less
            "| a |\n|---|---|",              # two below one
            "|---|---|\n| a | b |",          # no header
            "a\n---",                        # no pipe
            "| a | b |\n|---|-x-|\n| c | d", # not a delimiter row
            "| a |",                         # one row only
          }.each do |text|
            render("<p>#{text}</p>", text).should eq("<p>#{text}</p>")
          end
        end

        it "leaves a table that is not in the README, or has other pipes there" do
          html = "<p>| a | b |\n|---|---|\n| c | d |</p>"

          render(html, "No table here.").should eq(html)
          render(html, "| a | b |\n|---|---|\n| c d |").should eq(html)
        end

        it "leaves a table when an example in the README has the same rows and other cells" do
          html = "<p>| a | b | c |\n|---|---|</p>"
          table_text = "| a | b \\| c |\n|---|---|"

          render(html, table_text).should eq(table("<th>a</th><th>b | c</th>"))
          render(html, "```\n#{table_text}\n```\n\n#{table_text}").should eq(table("<th>a</th><th>b | c</th>"))
          render(html, "```\n| a \\| b | c |\n|---|---|\n```\n\n#{table_text}").should eq(html)
        end

        it "leaves tables when the page has more of them than the README shows, as with one in a quotation" do
          html = "<p>| a | b | c |\n|---|---|</p>"
          both = "<blockquote>\n#{html}\n</blockquote>\n\n#{html}"

          render(both, "> | a \\| b | c |\n> |---|---|\n\n| a | b \\| c |\n|---|---|").should eq(both)
        end

        it "leaves a table with a tag that is open at the end of a cell" do
          {"<em>a | b</em>", "<em>a | b", "<em>a</strong> | b", "a</em> | b"}.each do |header|
            html = "<p>#{header}\n---|---</p>"

            render(html, "*a | b*\n---|---").should eq(html)
          end
        end
      end
    end
  end
end
