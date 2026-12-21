require "./spec_helper"
require "../../src/installed_copy_digests"

# Opens *depth* nested `remember_during` blocks and calls *innermost* inside
# the deepest one. The block is captured because a yielding method cannot
# call itself.
private def open_nested_scopes(depth : UInt16, &innermost : -> Nil) : Nil
  if depth == 0
    innermost.call
  else
    Shards::InstalledCopyDigests.remember_during do
      open_nested_scopes(depth - 1, &innermost)
    end
  end
end

module Shards
  describe InstalledCopyDigests do
    describe ".digest_of" do
      it "computes every time outside remember_during" do
        count_of_computations = 0_u8
        2.times do
          InstalledCopyDigests.digest_of("/copies/web") { count_of_computations += 1; "sha256-v2:a" }.should eq("sha256-v2:a")
        end

        count_of_computations.should eq(2)
        InstalledCopyDigests.remembering?.should be_false
        InstalledCopyDigests.remembered?("/copies/web").should be_false
      end

      it "computes once per copy inside remember_during, and forgets every digest when the block ends" do
        count_of_computations = 0_u8
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.remembering?.should be_true
          InstalledCopyDigests.remembered?("/copies/web").should be_false

          InstalledCopyDigests.digest_of("/copies/web") { count_of_computations += 1; "sha256-v2:a" }.should eq("sha256-v2:a")
          InstalledCopyDigests.remembered?("/copies/web").should be_true
          InstalledCopyDigests.digest_of("/copies/web") { count_of_computations += 1; "sha256-v2:b" }.should eq("sha256-v2:a")
          count_of_computations.should eq(1)

          InstalledCopyDigests.digest_of("/copies/api") { count_of_computations += 1; "sha256-v2:c" }.should eq("sha256-v2:c")
          count_of_computations.should eq(2)
        end

        InstalledCopyDigests.remembering?.should be_false
        InstalledCopyDigests.remembered?("/copies/web").should be_false
        InstalledCopyDigests.remembered?("/copies/api").should be_false
      end

      it "treats a relative path and its expanded form as one copy" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.digest_of("copies/web") { "sha256-v2:a" }
          InstalledCopyDigests.remembered?(File.expand_path("copies/web")).should be_true
          InstalledCopyDigests.digest_of(File.expand_path("copies/web")) { "sha256-v2:b" }.should eq("sha256-v2:a")
        end
      end

      it "returns but does not remember a digest computed while a forget ran" do
        InstalledCopyDigests.remember_during do
          digest = InstalledCopyDigests.digest_of("/copies/web") do
            InstalledCopyDigests.forget("/copies/api")
            "sha256-v2:a"
          end

          digest.should eq("sha256-v2:a")
          InstalledCopyDigests.remembered?("/copies/web").should be_false
        end
      end

      it "remembers nothing when the computation raises" do
        InstalledCopyDigests.remember_during do
          expect_raises(File::NotFoundError) do
            InstalledCopyDigests.digest_of("/copies/web") { raise File::NotFoundError.new("gone", file: "/copies/web") }
          end
          InstalledCopyDigests.remembered?("/copies/web").should be_false
        end
      end
    end

    describe ".forget" do
      it "forgets only the copy it names" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
          InstalledCopyDigests.digest_of("/copies/api") { "sha256-v2:b" }

          InstalledCopyDigests.forget("/copies/web")

          InstalledCopyDigests.remembered?("/copies/web").should be_false
          InstalledCopyDigests.remembered?("/copies/api").should be_true
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:c" }.should eq("sha256-v2:c")
        end
      end

      it "accepts a copy that was never remembered" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.forget("/copies/never")
          InstalledCopyDigests.remembered?("/copies/never").should be_false
        end
      end
    end

    describe ".stop_remembering" do
      it "forgets every copy and remembers none until the outermost block ends" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
          InstalledCopyDigests.digest_of("/copies/api") { "sha256-v2:b" }

          InstalledCopyDigests.stop_remembering

          InstalledCopyDigests.remembering?.should be_false
          InstalledCopyDigests.remembered?("/copies/web").should be_false
          InstalledCopyDigests.remembered?("/copies/api").should be_false
          count_of_computations = 0_u8
          2.times do
            InstalledCopyDigests.digest_of("/copies/web") { count_of_computations += 1; "sha256-v2:c" }.should eq("sha256-v2:c")
          end
          count_of_computations.should eq(2)
          InstalledCopyDigests.remembered?("/copies/web").should be_false
        end

        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.remembering?.should be_true
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:d" }
          InstalledCopyDigests.remembered?("/copies/web").should be_true
        end
      end

      it "keeps an outer block stopped when a nested block ends" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.remember_during { InstalledCopyDigests.stop_remembering }
          InstalledCopyDigests.remembering?.should be_false
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
          InstalledCopyDigests.remembered?("/copies/web").should be_false
        end
      end

      it "changes nothing outside remember_during" do
        InstalledCopyDigests.stop_remembering
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
          InstalledCopyDigests.remembered?("/copies/web").should be_true
        end
      end
    end

    describe ".current_scope" do
      it "is nil outside remember_during and once a script started" do
        InstalledCopyDigests.current_scope.should be_nil
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.current_scope.should_not be_nil
          InstalledCopyDigests.stop_remembering
          InstalledCopyDigests.current_scope.should be_nil
        end
      end

      it "keeps one number through nested blocks and forgets, and a new one for the next install" do
        first = InstalledCopyDigests.remember_during do
          scope = InstalledCopyDigests.current_scope
          InstalledCopyDigests.remember_during { InstalledCopyDigests.current_scope.should eq(scope) }
          InstalledCopyDigests.forget("copy")
          InstalledCopyDigests.current_scope.should eq(scope)
          scope
        end
        InstalledCopyDigests.remember_during { InstalledCopyDigests.current_scope }.should_not eq(first)
      end
    end

    describe ".remember_during" do
      it "keeps digests until the outermost block ends" do
        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.remember_during do
            InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
          end
          InstalledCopyDigests.remembered?("/copies/web").should be_true
        end
        InstalledCopyDigests.remembered?("/copies/web").should be_false
      end

      it "returns the block's value and forgets every digest when the block raises" do
        InstalledCopyDigests.remember_during { 7_u8 }.should eq(7_u8)

        expect_raises(Exception, "script failed") do
          InstalledCopyDigests.remember_during do
            InstalledCopyDigests.digest_of("/copies/web") { "sha256-v2:a" }
            raise "script failed"
          end
        end
        InstalledCopyDigests.remembering?.should be_false
        InstalledCopyDigests.remembered?("/copies/web").should be_false
      end

      it "accepts 255 nested blocks and refuses the 256th" do
        open_nested_scopes(255_u16) do
          InstalledCopyDigests.remembering?.should be_true
          nil
        end
        InstalledCopyDigests.remembering?.should be_false

        expect_raises(Shards::Error, "Too many nested installs remember digests") do
          open_nested_scopes(256_u16) { nil }
        end
        InstalledCopyDigests.remembering?.should be_false
      end
    end
  end
end
