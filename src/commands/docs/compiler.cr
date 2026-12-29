require "../../errors"

module Shards
  module Commands
    class Docs < Command
      # Runs the compiler for `minecart docs --serve`, one run at a time, as a
      # child of the server. It is ended at a deadline or when the server
      # stops: asked first, killed after a grace period, and waited for.
      #
      # Programs that the compiler started are not looked for. Ctrl+C in a
      # terminal reaches them too, because they are in the same group. After
      # the deadline, or a signal to the server alone, they end by themselves.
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

        # Runs *command* with *arguments* and waits for its end. Raises
        # `Shards::Error` with the compiler's message when it fails, and with
        # the deadline when it is still running then.
        def run(command : String, arguments : Array(String)) : Nil
          status = File.open(@messages, "w") { |messages| run_until_deadline(command, arguments, messages) }
          raise Error.new(File.read(@messages).presence || "crystal docs failed") unless status.success?
        end

        # Ends the compiler that is running. A later `#run` is refused.
        def stop : Nil
          @stopped = true
          @running.try { |process| end_process(process) }
        end

        private def run_until_deadline(command : String, arguments : Array(String), messages : File) : Process::Status
          raise Error.new("The documentation server is stopping") if @stopped

          # A file takes the messages, so a program that the compiler left
          # behind cannot hold up the wait as it could with a pipe.
          process = Process.new(command, arguments, output: Process::Redirect::Inherit, error: messages)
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

        private def end_process(process : Process) : Nil
          process.terminate unless process.terminated?
          return if ended_within_grace?(process)

          process.terminate(graceful: false) unless process.terminated?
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
      end
    end
  end
end
