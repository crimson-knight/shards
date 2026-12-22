require "../../src/checksum"

# Counts the hashing passes over whole trees, so a spec can tell a digest that
# was read from a record from one computed again.
module Shards::Checksum
  class_property count_of_tree_hashes = 0_u32

  def self.compute(path : String) : String
    @@count_of_tree_hashes += 1
    previous_def
  end

  def self.compute_with_stats(path : String) : TreeDigest
    @@count_of_tree_hashes += 1
    previous_def
  end

  def self.compute_entries(path : String, list_of_relative_paths : Array(String)) : String?
    @@count_of_tree_hashes += 1
    previous_def
  end
end

# Lists each tree whose entries were compared with recorded stats, so a spec
# can tell a tree verified once per install from one verified at every check.
module Shards::Checksum
  class_property list_of_stat_compared_paths = [] of String

  def self.entries_unchanged?(path : String, list_of_stats : Array(EntryStat)) : Bool
    @@list_of_stat_compared_paths << path
    previous_def
  end
end

{% unless flag?(:win32) %}
  # Counts the `lstat` calls behind entry stats, so a spec can tell a walk that
  # reads each entry once from one that asks again.
  struct Shards::EntryStat
    class_property count_of_lstats = 0_u32
    class_getter list_of_stated_paths = [] of String

    def self.of(relative_path : String, full_path : String) : EntryStat?
      @@count_of_lstats += 1
      @@list_of_stated_paths << full_path
      previous_def
    end
  end
{% end %}
