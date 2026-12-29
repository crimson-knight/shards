require "../errors"

module Shards
  # Reads the answers of `git cat-file --batch` one after the other: a line with
  # the object id, `blob` and the size, then the text and a line end. An answer
  # that is missing, too large or cut off is an `Error`.
  struct GitBlobRecords
    # The largest file that is read into memory: 16 MiB.
    MAX_BYTES = 16_777_216_u32

    # *max_bytes* is the size of the largest text to accept.
    def initialize(@records : IO, @max_bytes : UInt32 = MAX_BYTES)
    end

    # The text of *blob*, which must be the next one that Git was asked for.
    def read(blob : String) : String
      size = @records.gets(256).to_s.lchop?("#{blob} blob ").try(&.chomp.to_u64?)
      raise Error.new("Git sent no file #{blob}") unless size
      raise Error.new("The file #{blob} has #{size} bytes, more than #{@max_bytes}") if size > @max_bytes

      text = @records.read_string(size.to_u32)
      raise Error.new("Git sent the file #{blob} without its end") unless @records.read_byte == '\n'.ord
      text
    rescue IO::EOFError
      raise Error.new("Git sent only a part of the file #{blob}")
    end
  end
end
