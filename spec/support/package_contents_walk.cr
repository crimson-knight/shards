# crystal: strict
require "json"
require "../unit/spec_helper"
require "../../src/package_contents"

module Shards
  # Walks four distinct paths. A sorted list of path/value pairs represents
  # an exact comparison in memory. Package specs check the real disk digests.
  class PackageContentsWalk
    private OMITTED = File.join("docs", "guide")
    private PATHS   = {OMITTED, "docs.txt", File.join("src", "docs", "guide"), File.join("src", "main")}
    private ROOTS   = ["docs"]
    @source = {".minecart-exclude" => "docs"}
    @histories = 0_u8
    @observations = 0_u16

    # Returns the count of ordered subsets and fresh comparisons.
    def perform : Tuple(UInt8, UInt16)
      visit
      {@histories, @observations}
    end

    private def visit : Nil
      @histories += 1_u8
      original = @source.to_a
      # Only the known top-level fixture is absent from a fresh install.
      fresh = @source.reject { |name, _| name == OMITTED }
      selected = PackageContents.retained(@source.keys, ROOTS)
      selected.should eq(fresh.keys)
      observed = @source.select { |name, _| selected.includes?(name) }
      observed.should eq(fresh)
      full = token(@source)
      subset = token(observed)
      compare(fresh, full, subset, observed)
      PATHS.each do |path|
        if @source.has_key?(path)
          if path == OMITTED
            @source[path] = "changed"
            compare(fresh, token(@source), subset, observed)
            token(@source).should_not eq(full)
            @source[path] = path
          else
            change(path, fresh, full, subset, observed)
          end
        else
          observed[path] = "added"
          compare(fresh, full, subset, observed)
          observed.delete(path)
          compare(fresh, full, subset, observed)
          @source[path] = path
          visit
          @source.delete(path).should eq(path)
        end
        @source.to_a.should eq(original)
        observed.should eq(fresh)
      end
    end

    private def change(path : String, fresh : Hash(String, String), full : String,
                       subset : String, observed : Hash(String, String)) : Nil
      # Every order of the selected entries must give the same comparison.
      keys = observed.keys
      keys.each_permutation do |order|
        copy = {} of String => String
        order.each { |name| copy[name] = observed[name] }
        compare(fresh, full, subset, copy)
      end

      observed[path] = "replacement"
      compare(fresh, full, subset, observed)
      observed[path] = path
      compare(fresh, full, subset, observed)
      observed.delete(path).should eq(path)
      compare(fresh, full, subset, observed)
      {File.join(File.dirname(path), "renamed"), File.join("moved", File.basename(path))}.each do |target|
        observed[target] = path
        compare(fresh, full, subset, observed)
        observed[path] = "replacement"
        compare(fresh, full, subset, observed)
        observed.delete(path)
        observed.delete(target)
        compare(fresh, full, subset, observed)
      end
      observed[path] = path
      compare(fresh, full, subset, observed)
    end

    private def token(entries : Hash(String, String)) : String
      entries.to_a.sort!.to_json
    end

    private def compare(fresh : Hash(String, String), full : String, subset : String, observed : Hash(String, String)) : Nil
      @observations += 1_u16
      actual = token(observed)
      reused = PackageContents.digest(full, subset, actual)
      expected = fresh == observed ? full : actual
      fail "Only an intact retained copy earns the source digest" unless reused == expected
      PackageContents.digest(full, nil, actual).should eq(actual)
    end
  end
end
