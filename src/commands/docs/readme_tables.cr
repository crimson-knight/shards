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
        private TAG           = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)[^<>]*>/
        private VOID_TAGS     = {"br", "img", "wbr", "input", "hr"}

        # Returns the page *html* with each table of *readme* in place of its
        # paragraph. A paragraph stays as it is when no table of the README
        # matches it, or when its cells do not hold complete tags. Tables that
        # match the same paragraph go by their order. When their cells differ and
        # the README has more of them than the page, for example one in a code
        # block, the paragraph stays as well. So it does when the page has more
        # of them, for example one in a quotation.
        def self.render(html : String, readme : String) : String
          source = readme.lines.map(&.strip)
          on_page = html.scan(PARAGRAPH).compact_map { |match| table_lines(match[1]) }.map { |_, rows| shape(rows) }.tally
          passed = Hash({String, Array(Int32)}, Int32).new(0)

          html.gsub(PARAGRAPH) do |paragraph, match|
            next paragraph unless parts = table_lines(match[1])
            text, rows = parts
            found = separators_of(rows, source)
            order = passed[shape(rows)]
            passed[shape(rows)] += 1
            alike = on_page[shape(rows)]
            next paragraph if found.size < alike || (found.size > alike && found.uniq.size > 1)

            table = table_html(rows, found[order])
            next paragraph unless table
            text.empty? ? table : "<p>#{text.join('\n')}</p>\n#{table}"
          end
        end

        # Returns the lines of a paragraph before its table, and the rows.
        private def self.table_lines(paragraph : String) : {Array(String), Array(String)}?
          lines = paragraph.lines.map(&.strip.rchop("<br />").rstrip)
          delimiter_at = lines.index { |line| line.includes?('|') && DELIMITER_ROW.matches?(line) }
          return if delimiter_at.nil? || delimiter_at.zero?
          {lines[0, delimiter_at - 1], lines[delimiter_at - 1..]}
        end

        # Returns what a table has in common on the page and in the README: the
        # delimiter row, and the number of pipes in each row.
        private def self.shape(rows : Array(String)) : {String, Array(Int32)}
          {rows[1], rows.map(&.count('|'))}
        end

        # Returns for each table of *source* with the shape of *rows* which
        # pipes of its rows separate cells.
        private def self.separators_of(rows : Array(String), source : Array(String)) : Array(Array(Array(Bool)))
          (0..source.size - rows.size).compact_map do |first|
            found = source[first, rows.size].map { |row| pipes(row) }
            found if {source[first + 1], found.map(&.size)} == shape(rows)
          end
        end

        # Returns for each pipe of a Markdown row whether it separates cells.
        private def self.pipes(source_row : String) : Array(Bool)
          source_row.scan(/\\[\\|]|\|/).map(&.[0]).reject("\\\\").map { |pipe| pipe == "|" }
        end

        private def self.table_html(rows : Array(String), separators : Array(Array(Bool))) : String?
          alignments = rows[1].strip('|').split('|').map { |cell| alignment(cell.strip) }
          list_of_cells = rows.map_with_index { |row, index| cells(row, separators[index]) }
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
