# module Shards::Commands::Docs::ReadmeTables

Shows the tables of a README as tables.

`crystal docs` leaves a Markdown table as a paragraph whose lines are
the rows, with the text of the cells already rendered.

## Class Methods

### `render(html : String) : String`

Returns the page *html* with each table in place of its paragraph.

A paragraph is a table when each of its lines starts and ends with a
pipe, the second line is a delimiter row, and every row has as many
cells as the header. Each cell holds whole tags only, so a pipe or a
line end inside a tag, or a comment, leaves the paragraph. Crystal
drops the backslash of an escaped pipe in plain text, so it counts
as a separator when checking the width of the row.

```
ReadmeTables.render("<p>| Day |\n|---|\n| Monday |</p>") # => "<table>..."
```

