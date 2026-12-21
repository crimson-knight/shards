require "../../src/install_scoped_memo"

# Tells how many values a memo still holds, so a spec can see that an ended
# install's values were freed.
class Shards::InstallScopedMemo(V)
  def count_of_kept_values : UInt32
    @values_by_key.size.to_u32
  end
end
