require "../../errors"

module Shards
  module Commands
    class Docs < Command
      # Runs the compiler for `minecart docs --serve`, one run at a time, and
      # ends it at a deadline or when the server stops.
      class Compiler
        # How long one run may take.
        DEADLINE = 10.minutes

        # How long a compiler that was asked to end may take before it is killed.
        GRACE = 5.seconds

        @running : Process? = nil
        @stopped = false

        # Keeps what the compiler prints about errors in the file *messages*.
        def initialize(@messages : String, @deadline : Time::Span = DEADLINE, @grace : Time::Span = GRACE)
        end

        # Runs *command* in a shell and waits for its end. Raises
        # `Shards::Error` with the compiler's message when it fails, and with
        # the deadline when it is still running then.
        def run(command : String) : Nil
          status = File.open(@messages, "w") { |messages| run_until_deadline(command, messages) }
          raise Error.new(File.read(@messages).presence || "crystal docs failed") unless status.success?
        end

        # Ends the compiler that is running. A later `#run` is refused.
        def stop : Nil
          @stopped = true
          @running.try { |process| end_process(process) }
        end

        private def run_until_deadline(command : String, messages : File) : Process::Status
          raise Error.new("The documentation server is stopping") if @stopped

          # A file takes the messages, so a program that the compiler left
          # behind cannot hold up the wait as it could with a pipe.
          process = Process.new(command, shell: true, output: Process::Redirect::Inherit, error: messages)
          @running = process
          ended = Channel(Process::Status).new(1)
          spawn { ended.send(process.wait) }

          select
          when status = ended.receive
            status
          when timeout(@deadline)
            end_process(process)
            raise Error.new("Error: crystal docs was stopped because it was still running after #{@deadline} (hours:minutes:seconds)")
          end
        ensure
          @running = nil
        end

        # Ends the programs that *process* started, which may be what it waits
        # for, and then *process*: it is asked first, and killed after the
        # grace period with what it started since.
        private def end_process(process : Process) : Nil
          kill(descendants(process.pid))
          process.terminate unless process.terminated?
          return if ended_within_grace?(process)

          helpers = descendants(process.pid)
          process.terminate(graceful: false) unless process.terminated?
          kill(helpers)
          ended_within_grace?(process)
        end

        private def ended_within_grace?(process : Process) : Bool
          started = Time.utc
          until process.terminated?
            return false if Time.utc - started > @grace
            sleep 10.milliseconds
          end
          true
        end

        private def kill(pids : Array(Int64)) : Nil
          {% unless flag?(:win32) %}
            pids.each do |pid|
              Process.signal(Signal::KILL, pid)
            rescue RuntimeError
              # It ended since the processes were listed.
            end
          {% end %}
        end

        # Returns the processes that *pid* started, and those that they started.
        # Windows has no `ps`, so there the list is empty.
        private def descendants(pid : Int64) : Array(Int64)
          list = IO::Memory.new
          {% unless flag?(:win32) %}
            Process.run("ps", ["-A", "-o", "pid=", "-o", "ppid="], output: list)
          {% end %}
          children = list.to_s.lines.compact_map(&.split.compact_map(&.to_i64?)).group_by(&.last)

          found = [pid]
          found.each { |parent| children[parent]?.try(&.each { |child| found << child.first }) }
          found.skip(1)
        rescue IO::Error
          [] of Int64
        end
      end
    end
  end
end
