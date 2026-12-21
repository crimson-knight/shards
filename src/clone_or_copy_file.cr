{% if flag?(:darwin) %}
  lib LibC
    # From <sys/clonefile.h>: copy-on-write clone of a file on APFS.
    fun clonefile(src : Char*, dst : Char*, flags : UInt32) : Int
  end
{% end %}

module Shards::Helpers
  # Writes *destination_path* as a copy of the regular file *source_path*,
  # replacing any file or link already there (a link is replaced, not
  # written through). On macOS the copy is an APFS clone,
  # which shares the source's blocks until either file changes; where the
  # volume cannot clone (another volume, HFS+, another OS) it is a plain copy
  # with the same bytes. Returns true when the copy is a clone.
  def self.clone_or_copy_file(source_path : String, destination_path : String) : Bool
    File.delete(destination_path) if File.info?(destination_path, follow_symlinks: false)

    {% if flag?(:darwin) %}
      return true if LibC.clonefile(source_path.check_no_null_byte, destination_path.check_no_null_byte, 0_u32) == 0
    {% end %}

    File.copy(source_path, destination_path)
    false
  end
end
