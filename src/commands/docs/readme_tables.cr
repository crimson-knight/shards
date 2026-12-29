module Shards
  module Commands
    class Docs < Command
      # Shows the tables of a README as tables.
      #
      # `crystal docs` leaves a Markdown table as a paragraph whose lines are
      # the rows, with the text of the cells already rendered.
      module ReadmeTables
        private PARAGRAPH     = /<p>(.*?)<\/p>/m
        private ROW           = /\A\|(.*)\|\z/
        private DELIMITER_ROW = /\A\|(?:\s*:?-+:?\s*\|)+\z/
        private TAG           = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)(?:[^<>"']|"[^"]*"|'[^']*')*>/
        private VOID_TAGS     = {"br", "img", "wbr", "input", "hr"}

        # Returns the page *html* with each table in place of its paragraph.
        #
        # A paragraph is a table when each of its lines starts and ends with a
        # pipe, the second line is a delimiter row, and every row has as many
        # cells as the header. Tags must fit inside a single cell. Crystal
        # drops the backslash of an escaped pipe in plain text, so it counts
        # as a separator when checking the width of the row.
        #
        # ```
        # ReadmeTables.render("<p>| Day |\n|---|\n| Monday |</p>") # => "<table>..."
        # ```
        def self.render(html : String) : String
          html.gsub(PARAGRAPH) { |paragraph, match| table(match[1]) || paragraph }
        end

        private def self.table(paragraph : String) : String?
          lines = paragraph.lines.map(&.strip.rchop("<br />").rstrip)
          return unless lines.size > 1 && DELIMITER_ROW.matches?(lines[1])

          rows = lines.compact_map { |line| cells(line) }
          return unless rows.size == lines.size && rows.all? { |row| row.size == rows[0].size }
          return unless rows.all?(&.all? { |cell| complete_tags?(cell) })

          table_html(rows[0], rows[1].map { |cell| alignment(cell) }, rows.skip(2))
        end

        # After splitting, neither fragment of a tag would match TAG.
        private def self.cells(line : String) : Array(String)?
          line.scan(TAG) { |match| return if match[0].includes?('|') }
          line.match(ROW).try(&.[1].split('|').map(&.strip))
        end

        private def self.table_html(header : Array(String), alignments : Array(String), rows : Array(Array(String))) : String
          String.build do |io|
            io << "<table>\n<thead>\n"
            write_row(io, "th", header, alignments)
            io << "</thead>\n<tbody>\n"
            rows.each { |row| write_row(io, "td", row, alignments) }
            io << "</tbody>\n</table>"
          end
        end

        private def self.write_row(io : IO, tag : String, cells : Array(String), alignments : Array(String)) : Nil
          io << "<tr>"
          cells.zip(alignments) { |cell, alignment| io << '<' << tag << alignment << '>' << cell << "</" << tag << '>' }
          io << "</tr>\n"
        end

        private def self.alignment(delimiter : String) : String
          side = case {delimiter.starts_with?(':'), delimiter.ends_with?(':')}
                 when {true, true}  then "center"
                 when {true, false} then "left"
                 when {false, true} then "right"
                 end
          side ? %( style="text-align: #{side}") : ""
        end

        private def self.complete_tags?(cell : String) : Bool
          open_tags = [] of String
          cell.scan(TAG) do |match|
            next if match[2].in?(VOID_TAGS)
            if match[1].empty?
              open_tags << match[2]
            elsif open_tags.pop? != match[2]
              return false
            end
          end
          open_tags.empty?
        end
      end
    end
  end
end
