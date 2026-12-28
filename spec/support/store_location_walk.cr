# crystal: strict
require "../../src/store_locations"

module Shards
  # Each node is a report left by a distinct ordered subset of four volumes.
  # A transition starts from its serialized bytes, as a second tool would.
  class StoreLocationWalk
    private VOLUMES = {"/A", "/B", "/C", "/D"}
    @visits = 0_u8
    @writes = 0_u16
    @expected = {} of String => String

    # Returns the number of distinct histories and checked writes.
    def perform : Tuple(UInt8, UInt16)
      visit(StoreLocations.new)
      {@visits, @writes}
    end

    private def visit(saved : StoreLocations) : Nil
      @visits += 1_u8
      saved.minecart_trees.should eq(@expected)
      original = saved.to_json
      VOLUMES.each do |volume|
        if previous = @expected[volume]?
          change(saved, volume, previous)
        else
          trees = "#{volume}/trees"
          added = check(saved, @expected, volume, trees)
          @expected[volume] = trees
          visit(added)
          @expected.delete(volume).should eq(trees)
        end
        saved.to_json.should eq(original)
        saved.minecart_trees.should eq(@expected)
      end
    end

    private def change(saved : StoreLocations, volume : String, previous : String) : Nil
      # Another writer removes a key. The next publication restores it.
      missing = StoreLocations.from_json(saved.to_json)
      missing.minecart_trees.delete(volume).should eq(previous)
      reduced = @expected.dup
      reduced.delete(volume)
      check(missing, reduced, volume, previous)

      # Replacing or renaming a directory changes only its volume.
      {"/home/fallback", "#{volume}/renamed"}.each do |replacement|
        changed = check(saved, @expected, volume, replacement)
        check(changed, @expected.merge({volume => replacement}), volume, previous)
      end

      # A move leaves the former volume's last selection in the report.
      # Test each target with its existing contents and after a replacement.
      VOLUMES.each do |target|
        next if target == volume
        trees = "#{target}/trees"
        moved = check(saved, @expected, target, trees)
        check(moved, @expected.merge({target => trees}), target, "/home/fallback")
      end

      # Other tools may reserialize the map in any order. Move this key to
      # each position and require the same result and preserved key order.
      reduced_keys = reduced.keys
      @expected.size.times do |index|
        keys = reduced_keys.dup
        keys.insert(index, volume)
        reordered = StoreLocations.new
        keys.each { |key| reordered.record(key, @expected[key], "/mirrors") }
        check(reordered, @expected, volume, previous).minecart_trees.keys.should eq(keys)
      end
    end

    private def check(saved : StoreLocations, expected : Hash(String, String), volume : String, trees : String) : StoreLocations
      @writes += 1_u16
      bytes = saved.to_json
      observed = StoreLocations.from_json(bytes)
      entries = observed.minecart_trees
      entries.should eq(expected)
      observed.record(volume, trees, "/mirrors").should eq(expected[volume]? != trees)
      updated = expected.merge({volume => trees})
      entries.should eq(updated)
      observed.minecart_trees.object_id.should eq(entries.object_id)
      fresh = StoreLocations.new
      updated.each { |key, path| fresh.record(key, path, "/mirrors") }
      observed.minecart_trees.should eq(fresh.minecart_trees)
      observed.minecart_mirrors.should eq(fresh.minecart_mirrors)
      observed.minecart_reason.should eq(fresh.minecart_reason)
      written = observed.to_json
      observed.record(volume, trees, "/mirrors").should be_false
      observed.to_json.should eq(written)
      saved.to_json.should eq(bytes)
      observed
    end
  end
end
