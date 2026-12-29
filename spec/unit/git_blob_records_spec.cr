require "./spec_helper"

private FIRST  = "a" * 40
private SECOND = "b" * 40

private def records(answers : String, max_bytes : UInt32 = 4_u32) : Shards::GitBlobRecords
  Shards::GitBlobRecords.new(IO::Memory.new(answers), max_bytes)
end

describe Shards::GitBlobRecords do
  describe "#read" do
    it "reads the texts in the order they were asked for" do
      answers = records("#{FIRST} blob 3\na\nb\n#{SECOND} blob 1\nc\n")
      answers.read(FIRST).should eq("a\nb")
      answers.read(SECOND).should eq("c")
    end

    it "reads an empty text" do
      records("#{FIRST} blob 0\n\n").read(FIRST).should eq("")
    end

    context "at the boundary of the largest text" do
      it "reads all of it" do
        records("#{FIRST} blob 4\nabcd\n").read(FIRST).should eq("abcd")
      end

      it "allows 16 MiB when no other size is given" do
        text = "x" * 16_777_216
        answers = IO::Memory.new("#{FIRST} blob 16777216\n#{text}\n")
        Shards::GitBlobRecords.new(answers).read(FIRST).bytesize.should eq(16_777_216)
      end
    end

    context "just past the boundary of the largest text" do
      it "refuses one byte more, and a size that no text can have" do
        expect_raises(Shards::Error, "The file #{FIRST} has 5 bytes, more than 4") do
          records("#{FIRST} blob 5\nabcde\n").read(FIRST)
        end
        expect_raises(Shards::Error, "The file #{FIRST} has 16777217 bytes, more than 16777216") do
          Shards::GitBlobRecords.new(IO::Memory.new("#{FIRST} blob 16777217\n")).read(FIRST)
        end
        expect_raises(Shards::Error, "Git sent no file #{FIRST}") do
          records("#{FIRST} blob 99999999999999999999\n").read(FIRST)
        end
      end
    end

    it "refuses an answer that is missing, of another file or of another kind" do
      {"", "#{FIRST} missing\n", "#{SECOND} blob 1\nc\n", "#{FIRST} tree 1\nc\n"}.each do |answers|
        expect_raises(Shards::Error, "Git sent no file #{FIRST}") { records(answers).read(FIRST) }
      end
    end

    it "refuses a text that is cut off" do
      expect_raises(Shards::Error, "Git sent only a part of the file #{FIRST}") do
        records("#{FIRST} blob 3\nab").read(FIRST)
      end
      expect_raises(Shards::Error, "Git sent the file #{FIRST} without its end") do
        records("#{FIRST} blob 3\nabc").read(FIRST)
      end
      expect_raises(Shards::Error, "Git sent the file #{FIRST} without its end") do
        records("#{FIRST} blob 3\nabcd\n").read(FIRST)
      end
    end
  end
end
