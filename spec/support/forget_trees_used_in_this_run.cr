require "../../src/tree_store"

# Lets a spec start "another run" in the same process.
class Shards::TreeStore
  def self.forget_trees_used_in_this_run : Nil
    @@paths_used_mutex.synchronize { @@paths_used_in_this_run.clear }
  end
end
