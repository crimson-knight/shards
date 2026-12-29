require "./spec_helper"
require "../../src/commands/docs"

# A program that runs for a minute.
private LONG = {% if flag?(:win32) %} {"ping", ["-n", "60", "127.0.0.1"]} {% else %} {"sleep", ["60"]} {% end %}

private def shell(script : String) : {String, Array(String)}
  {"sh", ["-c", script]}
end

private def compiler(deadline : Time::Span = 1.minute, grace : Time::Span = 5.seconds) : Shards::Commands::Docs::Compiler
  Shards::Commands::Docs::Compiler.new(File.join(tmp_path, "messages"), deadline, grace)
end

private def seconds(& : ->) : Float64
  started = Time.utc
  yield
  (Time.utc - started).total_seconds
end

module Shards::Commands
  describe Docs::Compiler do
    it "gives a run ten minutes" do
      Docs::Compiler::DEADLINE.should eq(10.minutes)
    end

    describe "#run" do
      it "stops a compiler at the deadline and names it" do
        error = nil
        seconds { error = expect_raises(Error) { compiler(200.milliseconds).run(*LONG) } }.should be_close(0.2, 4.0)

        error.try(&.message).should eq(
          "Error: crystal docs was stopped because it was still running after 00:00:00.200000000 (hours:minutes:seconds)")
      end

      {% unless flag?(:win32) %}
        it "returns when the compiler ends well before the deadline" do
          compiler(5.seconds).run("sleep", ["0.1"]).should be_nil
        end

        it "raises the compiler's message, or says that it failed" do
          expect_raises(Error, "Error: no such type") { compiler.run(*shell("echo 'Error: no such type' >&2; exit 1")) }
          error = expect_raises(Error) { compiler.run(*shell("exit 1")) }
          error.message.should eq("crystal docs failed")
        end

        it "waits for a compiler that ends when asked, and lets it finish" do
          cleaned = File.join(tmp_path, "cleaned")
          script = "trap 'sleep 0.3; echo > #{cleaned}; exit 1' TERM; while :; do sleep 0.05; done"

          expect_raises(Error, "still running after") { compiler(300.milliseconds).run(*shell(script)) }
          File.exists?(cleaned).should be_true
        end

        it "kills a compiler that does not listen, and waits for its end" do
          own = File.join(tmp_path, "own")
          script = "trap '' TERM; echo $$ > #{own}; while :; do sleep 0.05; done"

          seconds do
            expect_raises(Error, "still running after") { compiler(500.milliseconds, 500.milliseconds).run(*shell(script)) }
          end.should be_close(1.0, 0.9)
          Process.exists?(File.read(own).to_i64).should be_false
        end

        it "passes each argument as one word" do
          file = File.join(tmp_path, "two words; $HOME")

          compiler.run("touch", [file]).should be_nil
          File.exists?(file).should be_true
        end

        it "does not wait for a program that the compiler left behind" do
          seconds { compiler.run(*shell("sleep 8 &")) }.should be < 4
        end
      {% end %}
    end

    describe "#stop" do
      it "ends the compiler that is running and refuses the next one" do
        running = compiler
        ended = Channel(Exception?).new
        spawn do
          running.run(*LONG)
          ended.send(nil)
        rescue ex : Error
          ended.send(ex)
        end
        sleep 100.milliseconds

        seconds { running.stop; ended.receive.should be_a(Error) }.should be < 4
        error = expect_raises(Error) { running.run(*LONG) }
        error.message.should eq("The documentation server is stopping")
      end

      it "has nothing to end when no compiler is running" do
        compiler.stop.should be_nil
      end
    end
  end
end
