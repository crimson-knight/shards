require "./spec_helper"
require "../../src/install_scoped_memo"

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
