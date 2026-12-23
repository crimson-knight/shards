require "./logger"
require "./tree_store"

module Shards
  # Keeps the tree store within its limits after an install: removes every
  # tree unused for the given number of days, then the least recently used
  # ones while the store takes more than the given bytes. It also removes what
  # dead processes left in staging, and the lock files of trees gone for a day.
  #
  # Trees this run used stay, whatever the limits. So do trees another process
  # holds a lock on: no pass waits for a lock. A limit of zero removes every
  # other tree after each install. Otherwise a pass runs once a day, and after
  # a tree was added, so most warm installs read one file time here.
  #
  # An install that got this far has succeeded; a store that cannot be cleaned
  # (a read-only cache) is left alone.
  class RemoveUnusedTrees
    def initialize(@store : TreeStore, @max_days : UInt16, @max_bytes : UInt64)
      @has_announced_removal = false
    end

    def perform : Nil
      return unless keeps_only_this_run? || @store.removal_pass_due?

      @store.with_removal_pass do
        remove_trees_unused_too_long
        remove_least_recently_used_trees
        @store.remove_all_abandoned_staging
        @store.remove_idle_lock_files
      end
    rescue ex : IO::Error
      Log.debug(exception: ex) { "Unused trees stay in #{@store.root}" }
    end

    private def keeps_only_this_run? : Bool
      @max_days.zero? || @max_bytes.zero?
    end

    private def remove_trees_unused_too_long : Nil
      now = Time.utc
      list_removable_trees.each do |tree|
        remove(tree) if @max_days.zero? || now - tree.last_used_at >= @max_days.days
      end
    end

    # Trees that must stay count toward the size too.
    private def remove_least_recently_used_trees : Nil
      bytes_by_tree_id = @store.list_tree_ids.to_h { |tree_id| {tree_id, @store.disk_bytes(tree_id)} }
      total_bytes = bytes_by_tree_id.each_value.sum(0_u64)
      list_removable_trees.each do |tree|
        break if total_bytes <= @max_bytes

        # A tree stored since the sizes were read is not part of the total.
        tree_bytes = bytes_by_tree_id[tree.tree_id]?
        total_bytes -= tree_bytes if tree_bytes && remove(tree)
      end
    end

    private def list_removable_trees : Array(TreeStore::StoredTree)
      @store.list_stored_trees.reject { |tree| @store.used_in_this_run?(tree.tree_id) }
    end

    private def remove(tree : TreeStore::StoredTree) : Bool
      unless @has_announced_removal
        # Deleting a large tree takes seconds; say what the install is doing.
        Log.info { "Removing source trees from the cache that are past its limits" }
        @has_announced_removal = true
      end
      @store.remove_unless_used(tree)
    end
  end
end
