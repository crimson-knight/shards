require "./spec_helper"
require "../../src/install_scoped_memo"
require "../support/count_kept_memo_values"

module Shards
  describe InstallScopedMemo do
    it "computes on every fetch outside an install and keeps nothing" do
      memo = InstallScopedMemo(UInt8).new
      count_of_computations = 0_u8
      2.times { memo.fetch("key") { count_of_computations += 1 } }
      count_of_computations.should eq(2)
    end

    it "computes each key once during an install" do
      memo = InstallScopedMemo(UInt8).new
      count_of_computations = 0_u8
      InstalledCopyDigests.remember_during do
        memo.fetch("first") { count_of_computations += 1 }.should eq(1)
        memo.fetch("first") { count_of_computations += 1 }.should eq(1)
        memo.fetch("second") { count_of_computations += 1 }.should eq(2)
      end
      count_of_computations.should eq(2)
    end

    it "computes again in the next install" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during { memo.fetch("key") { 1_u8 } }
      InstalledCopyDigests.remember_during { memo.fetch("key") { 2_u8 } }.should eq(2)
    end

    it "computes on every fetch once a script started, and keeps nothing from before" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        memo.fetch("key") { 1_u8 }
        InstalledCopyDigests.stop_remembering
        memo.fetch("key") { 2_u8 }.should eq(2)
        memo.fetch("key") { 3_u8 }.should eq(3)
      end
    end

    it "drops a value still being computed when its install ends, and keeps the next install's values" do
      memo = InstallScopedMemo(UInt8).new
      started = Channel(Nil).new
      release = Channel(Nil).new
      finished = Channel(UInt8).new
      InstalledCopyDigests.remember_during do
        spawn do
          late_value = memo.fetch("late") do
            started.send(nil)
            release.receive
            1_u8
          end
          finished.send(late_value)
        end
        started.receive
      end

      InstalledCopyDigests.remember_during do
        memo.fetch("kept") { 2_u8 }
        release.send(nil)
        finished.receive.should eq(1)
        memo.fetch("kept") { 3_u8 }.should eq(2)
        memo.fetch("late") { 4_u8 }.should eq(4)
      end
    end

    it "drops a value whose computation a script start overtook" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        overtaken_value = memo.fetch("key") do
          InstalledCopyDigests.stop_remembering
          1_u8
        end
        overtaken_value.should eq(1)
        memo.fetch("key") { 2_u8 }.should eq(2)
      end
      InstalledCopyDigests.remember_during { memo.fetch("key") { 3_u8 } }.should eq(3)
    end

    it "keeps nothing when the computation raises" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        expect_raises(Exception, "failed") { memo.fetch("key") { raise "failed" } }
        memo.fetch("key") { 1_u8 }.should eq(1)
      end
    end

    it "returns a value remembered during the install without computing it" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        memo.fetch("key") { 1_u8 }
        memo.remember("key", 2_u8)
        memo.fetch("key") { 3_u8 }.should eq(2)
      end
    end

    it "keeps nothing remembered outside an install" do
      memo = InstallScopedMemo(UInt8).new
      memo.remember("key", 1_u8)
      InstalledCopyDigests.remember_during { memo.fetch("key") { 2_u8 } }.should eq(2)
    end

    it "frees an ended install's values at the first fetch or remember outside an install" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        memo.fetch("first") { 1_u8 }
        memo.fetch("second") { 2_u8 }
        memo.count_of_kept_values.should eq(2)
      end
      memo.count_of_kept_values.should eq(2)
      memo.fetch("third") { 3_u8 }
      memo.count_of_kept_values.should eq(0)

      InstalledCopyDigests.remember_during { memo.fetch("first") { 1_u8 } }
      memo.count_of_kept_values.should eq(1)
      memo.remember("third", 3_u8)
      memo.count_of_kept_values.should eq(0)
    end

    it "forgets a key" do
      memo = InstallScopedMemo(UInt8).new
      InstalledCopyDigests.remember_during do
        memo.fetch("key") { 1_u8 }
        memo.forget("key")
        memo.fetch("key") { 2_u8 }.should eq(2)
      end
    end

    it "keeps a nil value as a value" do
      memo = InstallScopedMemo(UInt8?).new
      count_of_computations = 0_u8
      InstalledCopyDigests.remember_during do
        2.times { memo.fetch("key") { count_of_computations += 1; nil }.should be_nil }
      end
      count_of_computations.should eq(1)
    end
  end
end
