require "html"

module Shards
  module Commands
    class Docs < Command
      # Shows the tables of a README as tables.
      #
      # `crystal docs` leaves a Markdown table as a paragraph whose lines are
      # the rows, with the text of the cells already rendered. A `\|` has lost
      # its backslash there, so the README itself tells which pipes separate
      # cells.
      module ReadmeTables
        private PARAGRAPH     = /<p>(.*?)<\/p>/m
        private DELIMITER_ROW = /\A\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\z/
        private TAG           = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)[^<>]*?(\/?)>/
        private VOID_TAGS     = {"br", "img", "wbr", "input", "hr"}

        # Returns the page *html* with each table of *readme* in place of its
        # paragraph. A paragraph that does not match a table of the README, or
        # whose cells do not hold complete tags, stays as it is.
        def self.render(html : String, readme : String) : String
          source = readme.lines.map(&.strip)
          next_line = 0_u32
          html.gsub(PARAGRAPH) do |paragraph, match|
            lines = match[1].lines.map(&.strip.rchop("<br />").rstrip)
            delimiter_at = lines.index { |line| line.includes?('|') && DELIMITER_ROW.matches?(line) }
            next paragraph if delimiter_at.nil? || delimiter_at.zero?

            text = lines[0, delimiter_at - 1]
            rows = lines[delimiter_at - 1..]
            header_at = find_rows(rows, source, next_line)
            next paragraph unless header_at
            next_line = header_at + rows.size

            table = table_html(rows, source[header_at, rows.size])
            next paragraph unless table
            text.empty? ? table : "<p>#{text.join('\n')}</p>\n#{table}"
          end
        end

        # Returns where the lines of *rows* begin in *source*, from line *from* on.
        private def self.find_rows(rows : Array(String), source : Array(String), from : UInt32) : UInt32?
          (from..source.size - rows.size).find do |first|
            source[first + 1] == rows[1] && rows.each_index.all? do |index|
              rows[index].count('|') == pipes(source[first + index]).size
            end
          end
        end

        # Returns for each pipe of a Markdown row whether it separates cells.
        private def self.pipes(source_row : String) : Array(Bool)
          source_row.scan(/\\[\\|]|\|/).map(&.[0]).reject("\\\\").map { |pipe| pipe == "|" }
        end

        private def self.table_html(rows : Array(String), source : Array(String)) : String?
          alignments = rows[1].strip('|').split('|').map { |cell| alignment(cell.strip) }
          list_of_cells = rows.map_with_index { |row, index| cells(row, pipes(source[index])) }
          header = list_of_cells[0]
          return unless header.size == alignments.size
          return unless list_of_cells.all?(&.all? { |cell| complete_tags?(cell) })

          String.build do |io|
            io << "<table>\n<thead>\n"
            write_row(io, "th", header, alignments)
            io << "</thead>\n<tbody>\n"
            list_of_cells.skip(2).each { |cells| write_row(io, "td", cells, alignments) }
            io << "</tbody>\n</table>"
          end
        end

        private def self.write_row(io : IO, tag : String, cells : Array(String), alignments : Array(String)) : Nil
          io << "<tr>"
          alignments.each_with_index do |alignment, index|
            io << '<' << tag << alignment << '>' << cells[index]? << "</" << tag << '>'
          end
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

        # Splits a rendered *row* at the pipes that separate cells.
        private def self.cells(row : String, separates : Array(Bool)) : Array(String)
          cells = [""]
          row.split('|').each_with_index do |part, index|
            if index.zero?
              cells[0] = part
            elsif separates[index - 1]
              cells << part
            else
              # Only a code span still shows the backslash of `\|`.
              cells[-1] = "#{cells[-1].rchop('\\')}|#{part}"
            end
          end
          cells.shift if cells.size > 1 && cells.first.empty?
          cells.pop if cells.size > 1 && cells.last.empty?
          cells.map(&.strip)
        end

        private def self.complete_tags?(cell : String) : Bool
          open_tags = [] of String
          cell.scan(TAG) do |match|
            next if match[3] == "/" || match[2].in?(VOID_TAGS)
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
