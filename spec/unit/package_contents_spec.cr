require "./spec_helper"
require "../../src/package_contents"
require "../support/package_contents_walk"

# A table of observations of the real predicates supplies the inputs to
# each independent solver question. Keep the same witnesses in the specs.
private def check_package_rule(rule : String, cases : Array(String), valid : Bool, environment : ENV.class = ENV) : Nil
  if directory = environment["MINECART_PACKAGE_PROOF"]?
    File.write(File.join(directory, "#{rule}.smt2"), <<-SMT
      ; #{rule}
      (set-logic QF_LIA)
      (assert (or #{cases.join("\n  ")}))
      (check-sat)
      SMT
    )
  end
  fail rule unless valid
end

module Shards
  describe Shards::PackageContents do
    describe ".readable?" do
      it "limits a regular readable declaration before reading its bytes" do
        cases = [] of String
        valid = true
        sizes = (0_u64..153_u64).to_a + [256_u64, 257_u64, UInt64::MAX]
        4_u8.times do |bits|
          sizes.each do |bytes|
            actual = PackageContents.readable?(bits.bit(0) == 1, bits.bit(1) == 1, bytes)
            valid = false unless actual == (bits == 3_u8 && 4_u64 <= bytes <= 152_u64)
            cases << "(xor #{actual} (and (= #{bits} 3) (<= 4 #{bytes}) (<= #{bytes} 152)))"
          end
        end
        cases.size.should eq(628_u16)
        check_package_rule("A declaration must fit before the first read", cases, valid)
      end

      context "at the boundary of a readable file" do
        it "accepts four bytes and all fifteen CRLF lines" do
          PackageContents.readable?(true, true, 4_u64).should be_true
          PackageContents.readable?(true, true, 152_u64).should be_true
        end
      end

      context "just past the boundary of a readable file" do
        it "refuses three bytes, the next byte after the maximum and unusable entries" do
          PackageContents.readable?(true, true, 3_u64).should be_false
          PackageContents.readable?(true, true, 153_u64).should be_false
          PackageContents.readable?(false, true, 4_u64).should be_false
          PackageContents.readable?(true, false, 4_u64).should be_false
        end
      end
    end

    describe ".roots" do
      it "returns a fresh list or an empty list for a missing file" do
        directory = tmp_path
        path = File.join(directory, ".minecart-exclude")
        PackageContents.roots(directory).should be_empty
        File.write(path, "spec\ndocs\n")
        PackageContents.roots(directory).should eq(["spec", "docs"])
        File.write(path, "docs")
        PackageContents.roots(directory).should eq(["docs"])
        File.delete(path)
        PackageContents.roots(directory).should be_empty
      end

      context "at the boundary of a single literal" do
        it "accepts a complete root without a final newline" do
          File.write(File.join(tmp_path, ".minecart-exclude"), "spec")
          PackageContents.roots(tmp_path).should eq(["spec"])
        end
      end

      context "just past the boundary of a single literal" do
        it "refuses a truncated literal and duplicate roots" do
          {"spe", "spec\nspec", "docs ", "spec/data"}.each do |text|
            File.write(File.join(tmp_path, ".minecart-exclude"), text)
            expect_raises(Error, "Invalid .minecart-exclude") { PackageContents.roots(tmp_path) }
          end
        end

        {% unless flag?(:win32) %}
          it "refuses a declaration with no read permission" do
            path = File.join(tmp_path, ".minecart-exclude")
            File.write(path, "spec")
            File.chmod(path, 0o000)
            begin
              expect_raises(Error, "Invalid .minecart-exclude") { PackageContents.roots(tmp_path) }
            ensure
              File.chmod(path, 0o600)
            end
            PackageContents.roots(tmp_path).should eq(["spec"])
          end
        {% end %}
      end
    end

    describe ".trim?" do
      it "selects exactly one of the sixteen option combinations" do
        cases = [] of String
        valid = true
        16_u8.times do |bits|
          result = PackageContents.trim?(bits.bit(0) == 1, bits.bit(1) == 1, bits.bit(2) == 1, bits.bit(3) == 1)
          valid = false unless result == (bits == 3_u8)
          cases << "(xor #{result} (= #{bits} 3))"
        end
        cases.size.should eq(16_u8)
        check_package_rule("Only a declared Git package with a current lock and no script is trimmed", cases, valid)
      end

      context "at the boundary of an eligible install" do
        it "trims the declared Git copy" do
          PackageContents.trim?(true, true, false, false).should be_true
        end
      end

      context "just past the boundary of an eligible install" do
        it "keeps the full copy for each neighboring mode" do
          PackageContents.trim?(false, true, false, false).should be_false
          PackageContents.trim?(true, false, false, false).should be_false
          PackageContents.trim?(true, true, true, false).should be_false
          PackageContents.trim?(true, true, false, true).should be_false
        end
      end
    end

    describe ".retained" do
      it "keeps an identical nested name and a longer neighbor" do
        nested = File.join("src", "docs", "guide")
        paths = [File.join("docs", "guide"), nested, "docs.txt"]
        PackageContents.retained(paths, ["docs"]).should eq([nested, "docs.txt"])
        PackageContents.retained(paths, [] of String).should eq(paths)
      end

      context "at the boundary of an exact component" do
        it "keeps every missing or unrelated root" do
          PackageContents.retained(["docs"], ["spec"]).should eq(["docs"])
          PackageContents.retained(["docs2"], ["docs"]).should eq(["docs2"])
        end
      end

      context "just past the boundary of the retained paths" do
        it "excludes the exact name and its contents" do
          PackageContents.retained(["docs", File.join("docs", "guide")], ["docs"]).should be_empty
        end
      end
    end

    describe ".digest" do
      it "checks intact subsets, full installs and other contents with and without a comparison" do
        cases = [] of String
        valid = true
        {"subset", "other", "full"}.each do |actual|
          {"subset", "other", nil}.each do |expected|
            observed = PackageContents.digest("full", expected, actual)
            valid = false unless observed == (actual == expected ? "full" : actual)
            cases << "(xor #{observed == "full"} (or #{actual == "full"} (and #{!expected.nil?} #{expected == actual})))"
          end
        end
        cases.size.should eq(9_u8)
        check_package_rule("An unknown or differing subset keeps the observed digest", cases, valid)
      end

      it "agrees with a fresh comparison after every change to four entries" do
        PackageContentsWalk.new.perform.should eq({65_u8, 4178_u16})
      end

      context "at the boundary of an intact copy" do
        it "substitutes the source digest only for an exact projection" do
          PackageContents.digest("full", "subset", "subset").should eq("full")
          PackageContents.digest("full", "subset", "full").should eq("full")
        end
      end

      context "just past the boundary of an intact copy" do
        it "keeps the actual digest on mismatch and when a comparison is missing" do
          PackageContents.digest("full", "subset", "edited").should eq("edited")
          PackageContents.digest("full", nil, "edited").should_not eq("full")
          PackageContents.digest("full", nil, "edited").should eq("edited")
        end
      end
    end
  end
end
