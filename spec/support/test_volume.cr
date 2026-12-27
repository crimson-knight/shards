module Shards
  # Isolates temporary stores from both user and unit-test caches.
  def self.with_test_volume(& : ->) : Nil
    setting = ENV.delete("SHARDS_CACHE_PATH")
    previous_file = ENV["AGENTC_STORES_FILE"]?
    previous_cache = @@cache_path
    previous_choice = @@configured_cache
    begin
      ENV["AGENTC_STORES_FILE"] = File.expand_path(File.join(tmp_path, "registry", "stores.json"))
      @@configured_cache = nil
      @@cache_path = File.join(tmp_path, "home")
      yield
    ensure
      ENV["AGENTC_STORES_FILE"] = previous_file
      ENV["SHARDS_CACHE_PATH"] = setting
      @@cache_path = previous_cache
      @@configured_cache = previous_choice
    end
  end
end
