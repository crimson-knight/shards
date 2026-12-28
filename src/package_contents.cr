# crystal: strict
require "./errors"

module Shards
  # Defines the contents a Git library may omit from an installed copy.
  # The verified source, including this declaration, always stays complete.
  module PackageContents
    DECLARATION = ".minecart-exclude"
    INVALID     = "Invalid .minecart-exclude"
    private ROOTS       = %w[spec docs bench benchmarks scripts examples samples fixtures conformance fuzz spikes output .github spec_disabled active_record_analysis]

    # Every literal may appear once. CRLF is the longest line ending.
    private SHORTEST = ROOTS.min_of(&.bytesize).to_u8
    private LONGEST  = ROOTS.sum(0_u8) { |root| root.bytesize.to_u8 + 2_u8 }

    # Returns whether a *regular*, *readable* declaration of *bytes* bytes
    # could contain a permitted list, before any file contents are read.
    def self.readable?(regular : Bool, readable : Bool, bytes : UInt64) : Bool
      regular && readable && SHORTEST <= bytes <= LONGEST
    end

    # Returns the literal root names declared by the copy at *directory*.
    # A missing declaration gives an empty list. An invalid or unreadable
    # declaration raises `Shards::Error` before any root is removed.
    def self.roots(directory : String) : Array(String)
      path = File.join(directory, DECLARATION)
      entry = begin
        File.info(path, follow_symlinks: false)
      rescue File::NotFoundError
        return [] of String
      end
      raise Error.new(INVALID) unless readable?(entry.file?, (entry.permissions.value & 0o444) != 0, entry.size.to_u64)
      File.open(path) do |file|
        raise Error.new(INVALID) unless file.info.same_file?(entry)
        text = file.read_string(entry.size.to_i32)
        raise Error.new(INVALID) unless file.read_byte.nil? && text.valid_encoding?
        list = text.lines
        unless !list.empty? && list.uniq.size == list.size && list.all? { |root| ROOTS.includes?(root) }
          raise Error.new(INVALID)
        end
        list
      end
    rescue IO::Error
      raise Error.new(INVALID)
    end

    # Trims only a *git* source with *declared* development folders.
    # A *legacy* v1 digest follows links. A *postinstall* script can read
    # any source file. Both require a complete copy.
    def self.trim?(git : Bool, declared : Bool, legacy : Bool, postinstall : Bool) : Bool
      git && declared && !legacy && !postinstall
    end

    # Keeps entries in *paths* whose first native component is outside
    # *roots*. Nested matches and longer sibling names remain installed.
    def self.retained(paths : Array(String), roots : Array(String)) : Array(String)
      paths.reject { |relative| roots.includes?(Path.new(relative).parts.first) }
    end

    # Returns the full *source* digest only for an exact match between the
    # *expected* subset and *actual* copy. If any expected entry is missing,
    # keep the observed digest. An unchanged older full copy also verifies.
    def self.digest(source : String, expected : String?, actual : String) : String
      expected == actual ? source : actual
    end
  end
end
