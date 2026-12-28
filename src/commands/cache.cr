require "./command"
require "../tree_store"

module Shards
  module Commands
    # Shows the source trees Minecart keeps in the cache, or removes them.
    class Cache < Command
      # *args* holds what follows `cache`, without the general options. Anything
      # but one subcommand is refused before the store is touched.
      def run(args : Array(String)) : Nil
        if unknown_option = args.find(&.starts_with?('-'))
          raise Error.new("Unknown option for cache: #{unknown_option}. Use: minecart cache [status|clear]")
        end

        subcommand = args[0]? || "status"
        unless subcommand.in?("status", "clear")
          raise Error.new("Unknown cache subcommand: #{subcommand}. Use: status, clear")
        end
        if unexpected_argument = args[1]?
          raise Error.new("Unexpected argument for cache #{subcommand}: #{unexpected_argument}. Use: minecart cache [status|clear]")
        end

        subcommand == "clear" ? clear(TreeStore.in_cache) : show_status
      end

      private def show_status(output : IO = STDOUT, environment : ENV.class = ENV) : Nil
        max_days = Shards.cache_trees_max_days
        max_bytes = Shards.cache_trees_max_bytes
        if store = TreeStore.in_existing_cache
          list_of_tree_ids = store.list_tree_ids
          total_bytes = list_of_tree_ids.sum(0_u64) { |tree_id| store.disk_bytes(tree_id) }
          output.puts "Source trees: #{list_of_tree_ids.size}, #{in_words(total_bytes)}, in #{store.root}"
        elsif path = environment["SHARDS_CACHE_PATH"]?
          output.puts "Source trees: 0, #{in_words(0_u64)}, in #{File.join(File.expand_path(path), "minecart-trees")}"
        else
          output.puts "Source trees: 0, #{in_words(0_u64)}"
        end
        output.puts "Limits: #{max_days} days without use, #{in_words(max_bytes)} (SHARDS_CACHE_TREES_MAX_DAYS, SHARDS_CACHE_TREES_MAX_MB)"
      end

      # Removes every tree no process is using. The next install extracts what
      # it needs again.
      private def clear(store : TreeStore) : Nil
        removed_bytes = 0_u64
        list_removed, list_kept = store.list_stored_trees.partition do |tree|
          tree_bytes = store.disk_bytes(tree.tree_id)
          removed = store.remove_unless_used(tree)
          removed_bytes += tree_bytes if removed
          removed
        end
        store.remove_all_abandoned_staging
        store.remove_idle_lock_files

        puts "Source trees removed: #{list_removed.size}, #{in_words(removed_bytes)}"
        puts "Source trees kept: #{list_kept.size}, in use or not removable" unless list_kept.empty?
      end

      private def in_words(bytes : UInt64) : String
        "#{bytes.humanize(precision: 1, significant: false)}B"
      end
    end
  end
end
