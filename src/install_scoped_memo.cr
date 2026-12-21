require "./installed_copy_digests"

module Shards
  # Values computed once per install: each key's value is kept while the
  # current `InstalledCopyDigests` scope lasts (inside `remember_during`,
  # before any script starts) and read again only under that same scope.
  # Outside a scope every `fetch` computes afresh and keeps nothing, so a
  # long-running process (the compliance MCP server) never reads an old
  # value.
  #
  # Callers `remember` their own writes. A value another process may replace
  # during an install is kept with what tells it changed, and the caller
  # compares that at each read (see `InstalledCopyStats`).
  class InstallScopedMemo(V)
    @values_by_key = {} of String => V
    @scope : UInt64? = nil
    @mutex = Mutex.new

    # The value kept for *key* under the current scope, or the block's value,
    # kept when the scope is still the same once the block returns.
    def fetch(key : String, & : -> V) : V
      scope = InstalledCopyDigests.current_scope
      unless scope
        drop_values_of_an_ended_scope
        return yield
      end

      @mutex.synchronize do
        if @scope == scope && @values_by_key.has_key?(key)
          return @values_by_key[key]
        end
      end
      value = yield
      remember(key, value, scope)
      value
    end

    # Keeps *value* for *key*, after the caller wrote it, when a scope is
    # open; otherwise keeps nothing and drops every value of the ended scope.
    def remember(key : String, value : V) : Nil
      if scope = InstalledCopyDigests.current_scope
        remember(key, value, scope)
      else
        drop_values_of_an_ended_scope
      end
    end

    # Forgets the value of *key*.
    def forget(key : String) : Nil
      @mutex.synchronize { @values_by_key.delete(key) }
    end

    # Values of an ended scope are never read again; dropping them at the
    # first use outside a scope frees them in a long-running process.
    private def drop_values_of_an_ended_scope : Nil
      @mutex.synchronize do
        @values_by_key.clear
        @scope = nil
      end
    end

    # A value computed while its scope ended is dropped, so it neither
    # outlives that scope nor clears what a newer one already keeps.
    private def remember(key : String, value : V, scope : UInt64) : Nil
      @mutex.synchronize do
        return unless InstalledCopyDigests.current_scope == scope

        unless @scope == scope
          @values_by_key.clear
          @scope = scope
        end
        @values_by_key[key] = value
      end
    end
  end
end
