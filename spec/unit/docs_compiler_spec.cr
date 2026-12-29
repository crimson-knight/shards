require "./spec_helper"
require "../../src/commands/docs"

private LONG = {{ flag?(:win32) ? "ping -n 60 127.0.0.1" : "sleep 60" }}

private def compiler(deadline : Time::Span = 1.minute, grace : Time::Span = 5.seconds) : Shards::Commands::Docs::Compiler
  Shards::Commands::Docs::Compiler.new(File.join(tmp_path, "messages"), deadline, grace)
end

private def seconds(& : ->) : Float64
  started = Time.utc
  yield
  (Time.utc - started).total_seconds
end

# Waits until *condition* is true, for three seconds at most.
private def soon?(& : -> Bool) : Bool
  300.times do
    return true if yield
    sleep 10.milliseconds
  end
  false
end

module Shards::Commands
  describe Docs::Compiler do
    it "gives a run ten minutes" do
      Docs::Compiler::DEADLINE.should eq(10.minutes)
    end

    describe "#run" do
      it "stops a compiler at the deadline and names it" do
        error = nil
        seconds { error = expect_raises(Error) { compiler(200.milliseconds).run(LONG) } }.should be_close(0.2, 4.0)

        error.try(&.message).should eq(
          "Error: crystal docs was stopped because it was still running after 00:00:00.200000000 (hours:minutes:seconds)")
      end

      {% unless flag?(:win32) %}
        it "returns when the compiler ends well before the deadline" do
          compiler(5.seconds).run("sleep 0.1").should be_nil
        end

        it "raises the compiler's message, or says that it failed" do
          expect_raises(Error, "Error: no such type") { compiler.run("echo 'Error: no such type' >&2; exit 1") }
          error = expect_raises(Error) { compiler.run("exit 1") }
          error.message.should eq("crystal docs failed")
        end

        it "gives a compiler that was asked to end the time to do so" do
          cleaned = File.join(tmp_path, "cleaned")
          command = "trap 'sleep 0.3; echo > #{cleaned}; exit 1' TERM; while :; do sleep 0.05; done"

          expect_raises(Error, "still running after") { compiler(300.milliseconds).run(command) }
          File.exists?(cleaned).should be_true
        end

        it "ends the programs of a compiler that ends when asked" do
          first, second = File.join(tmp_path, "first"), File.join(tmp_path, "second")
          command = "sh -c 'sleep 60 & echo $! > #{second}; echo $$ > #{first}; wait' & trap 'exit 1' TERM; while :; do sleep 0.05; done"

          expect_raises(Error, "still running after") { compiler(500.milliseconds).run(command) }
          [first, second].each do |file|
            pid = File.read(file).to_i64
            soon? { !Process.exists?(pid) }.should be_true
          end
        end

        it "ends a compiler that does not listen, and the programs it started" do
          first, second = File.join(tmp_path, "first"), File.join(tmp_path, "second")
          helpers = [first, second].map { |file| "sh -c 'echo $$ > #{file}; sleep 60; true'" }
          own = File.join(tmp_path, "own")
          command = "trap '' TERM; echo $$ > #{own}; #{helpers.join("; ")}; while :; do sleep 0.05; done"

          seconds do
            expect_raises(Error, "still running after") { compiler(500.milliseconds, 500.milliseconds).run(command) }
          end.should be < 5
          [own, first, second].each do |file|
            pid = File.read(file).to_i64
            soon? { !Process.exists?(pid) }.should be_true
          end
        end

        it "does not wait for a program that the compiler left behind" do
          seconds { compiler.run("sleep 8 &") }.should be < 4
        end
      {% end %}
    end

    describe "#stop" do
      it "ends the compiler that is running and refuses the next one" do
        running = compiler
        ended = Channel(Exception?).new
        spawn do
          running.run(LONG)
          ended.send(nil)
        rescue ex : Error
          ended.send(ex)
        end
        sleep 100.milliseconds

        seconds { running.stop; ended.receive.should be_a(Error) }.should be < 4
        error = expect_raises(Error) { running.run(LONG) }
        error.message.should eq("The documentation server is stopping")
      end

      it "has nothing to end when no compiler is running" do
        compiler.stop.should be_nil
      end
    end
  end
end
