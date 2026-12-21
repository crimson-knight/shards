require "../../src/installed_copy_stats"

# Counts how often `lib/.shards.stats` is parsed and written, so a spec can
# tell a document kept for the install from one read again.
class Shards::InstalledCopyStats
  class_property count_of_disk_reads = 0_u32
  class_property count_of_writes = 0_u32

  # Runs between the rename that puts a write in place and the check that the
  # file is still that write, where another process may replace it.
  class_property after_rename : Proc(Nil)? = nil

  private def read_document_from_disk : Document?
    @@count_of_disk_reads += 1
    previous_def
  end

  private def write(document : Document) : Nil
    @@count_of_writes += 1
    previous_def
  end

  {% unless flag?(:win32) %}
    private def keep_written_document(document : Document, staged_stat : EntryStat?) : Nil
      @@after_rename.try(&.call)
      previous_def
    end
  {% end %}
end
